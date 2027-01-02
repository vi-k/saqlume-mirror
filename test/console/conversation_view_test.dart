import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderParagraph, RendererBinding;
import 'package:flutter/services.dart' show LogicalKeyboardKey, MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/formatting.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/chosen_ways.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/console/console_palette.dart';
import 'package:saqlume/console/conversation_pins.dart';
import 'package:saqlume/console/conversation_prompt.dart'
    show ConversationPrompt;
import 'package:saqlume/console/conversation_view.dart';
import 'package:saqlume/console/drawer_colour.dart'
    show historyPaint, questionPaint, tasksPaint;
import 'package:saqlume/console/drawer_line.dart'
    show DrawerLineColours, drawerLineColours;
import 'package:saqlume/console/held_sends.dart';
import 'package:saqlume/console/permission_presses.dart';
import 'package:saqlume/console/project_files.dart' show findInProjectNow;
import 'package:saqlume/console/sent_prompts.dart' show sentKeyOf, sentPrompts;
import 'package:saqlume/console/session_words.dart' show HeldTasks;
import 'package:saqlume/console/words_selection.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/conversation.dart';
import 'package:saqlume/core/model/pending_picker.dart';
import 'package:saqlume/core/native/native_control.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/markdown/md_doc.dart'
    show
        MdDoc,
        MdFrame,
        MdGround,
        MdLinkName,
        MdLook,
        MdNodeKind,
        MdNumberLinks;
import 'package:saqlume/markdown/md_find_bar.dart' show MdFindBar;
import 'package:saqlume/markdown/md_glyphs.dart' show MdGlyphs, MdPaint;
import 'package:saqlume/markdown/md_grid_selection.dart';
import 'package:saqlume/markdown/md_grid_view.dart';
import 'package:saqlume/markdown/md_inline.dart'
    show MdInk, MdRange, mdPlain, mdRuns;
import 'package:saqlume/markdown/md_layout.dart' show MdLayout;
import 'package:saqlume/markdown/md_map.dart';
import 'package:saqlume/panel/blocks/agents_block.dart' show agentStateColour;
import 'package:saqlume/shared/whole_commands.dart' show withoutJoiners;
import 'package:saqlume/tracker/tracker_book.dart' show trackerToldMark;
import 'package:saqlume/tracker/tracker_model.dart';
import 'package:saqlume/tracker/tracker_numbers.dart';
import 'package:saqlume/tracker/tracker_page.dart' show trackerPictureFill;

import '../markdown/md_grid_helpers.dart';
import '../support/snapshot_fixtures.dart';

/// The owner's word of 2026-11-12: «если история сдвинута наверх, то
/// сохранять позицию в истории и добавить кнопку как в claude: Jump to
/// bottom (click). только по-русски».
void main() {
  final opener = _Opener();
  var beeps = 0;
  final links = ConsoleLinks(
    opener: opener,
    home: '/tmp',
    hostNames: const {},
    note: (_) {},
    beep: () => beeps++,
  );
  final session = AgentSession.fromJson({
    ...agentSessionJson(state: 'idleInferred'),
    'conversation': {'key': 'claude:abc', 'length': 60},
  });
  final entries = [
    for (var i = 0; i < 60; i++)
      ConversationEntry(
        kind: ConversationEntryKind.answer,
        text: 'ответ $i',
        at: DateTime.utc(2026, 11, 12, 10, i),
      ),
  ];

  Future<void> show(
    WidgetTester tester, {
    int? place,
    ValueChanged<int?>? onPlace,
    List<ConversationEntry>? said,
    AgentSession? of,
    Color? edge,
    DrawerLineColours? colours,
    DrawerLineColours? tasks,
    HistoryFilter filter = HistoryFilter.all,
    ValueChanged<MdRange>? onWhole,
    MdRange? lit,
    ConversationTasks? trackerTasks,
    HeldTasks? heldTasks,
    ConsoleLinks? ownLinks,
    double height = 300,
    double width = 600,
    Brightness brightness = Brightness.light,
    Locale locale = const Locale('ru'),
    FocusNode? prompt,
    VoidCallback? onConsole,
    Future<bool?> Function(PermissionAsk ask, int option)? onAnswerPermission,
    void Function(String path)? onOpenFile,
    Widget? tabs,
    WordsSelection? selection,
  }) async {
    tester.view
      ..physicalSize = Size(width, height)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final view = ConversationView(
      session: of ?? session,
      read: (_) async => said ?? entries,
      links: ownLinks ?? links,
      place: place,
      onPlace: onPlace ?? (_) {},
      edge: edge,
      colours: colours,
      tasks: tasks,
      filter: filter,
      onWhole: onWhole,
      lit: lit,
      trackerTasks: trackerTasks,
      heldTasks: heldTasks,
      onConsole: onConsole,
      onAnswerPermission: onAnswerPermission,
      onOpenFile: onOpenFile,
      tabs: tabs,
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: brightness == Brightness.dark
            ? ThemeData(brightness: Brightness.dark)
            : null,
        home: Material(
          // With [prompt], History's own prompt under the page, as History
          // has it: what is pressed on the page goes into it.
          child: prompt == null
              ? WordsSelectionScope(selection: selection, child: view)
              : Column(
                  children: [
                    Expanded(child: view),
                    ConversationPrompt(
                      session: of ?? session,
                      focusNode: prompt,
                    ),
                  ],
                ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  /// A step's ground in History, brighter than History 2's [stepGround]:
  /// «"Сейчас" сделай чуть поярче» (the owner, 2026-11-26).
  Color historyStep(Brightness brightness, Color task) =>
      Color.lerp(answerGround(brightness), task, 0.5)!;

  /// How high the page's place is: the view's.
  double placeOf(WidgetTester tester) => 300;

  ScrollPosition scrolled(WidgetTester tester) => tester
      .state<ScrollableState>(
        find.descendant(
          of: find.byType(MdGridView),
          matching: find.byType(Scrollable),
        ),
      )
      .position;

  /// Where the scroll stands with the page's last line on the bottom,
  /// short of the end of a page that scrolls past it.
  double textEnd(WidgetTester tester) =>
      mdGridUnder(tester, find.byType(MdGridView)).textEnd;

  final jump = find.text('Перейти вниз');

  /// How wide the map on the page's right is: a character of the page,
  /// «сделай карту шириной в 1 символ» (the owner, 2026-11-26).
  double map(WidgetTester tester) =>
      mdGridUnder(tester, find.byType(MdGridView)).cellSize.width;
  final mapKey = find.byKey(const ValueKey('conversation-map'));

  // A conversation of their own: the pages read are kept by key, and the
  // cases after them read [session]'s.
  final ofTasks = AgentSession.fromJson({
    ...agentSessionJson(state: 'idleInferred'),
    'conversation': {'key': 'claude:tasks', 'length': 1},
  });

  // «нужен вариант печати номера задачи так, чтобы, встречая его, ты мог
  // его разворачивать - выводить название и оборачивать ссылкой, как это
  // делается в Jira» (the owner, 2026-11-28); «оставить ссылкой, но выводить
  // только в виде #NNN» (the owner's task 159, 2026-12-06).
  // Task 426: a routine's key the tracker has.
  testWidgets("a routine's key stands as a link, ⌘-click opens it", (
    tester,
  ) async {
    final said = [
      ConversationEntry(
        kind: ConversationEntryKind.answer,
        text: 'see @mail and @news',
        at: DateTime.utc(2026, 11, 12, 10),
      ),
    ];
    final tasks = _Tasks({})..routines.add('mail');
    await show(tester, said: said, of: ofTasks, trackerTasks: tasks);
    final shown = tester.widget<MdGridView>(find.byType(MdGridView));
    expect(shown.numbers?.routine?.call('mail'), 'saqlume-routine:mail');
    expect(shown.numbers?.routine?.call('news'), isNull);

    final view = tester.state<MdGridViewState>(find.byType(MdGridView));
    final grid = tester.getRect(find.byType(MdGridView));
    final cell = mdGridUnder(tester, find.byType(MdGridView)).cellSize;
    final page = conversationPage(said, time: (_) => '');
    final words = view.linesBetween(page.frames[0].start, null)!;
    // On «@mail», after «see ».
    final at = Offset(
      grid.left + (MdFrame.lead + 6.5) * cell.width,
      grid.top + words.top + cell.height / 2,
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.tapAt(at, kind: PointerDeviceKind.mouse);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump(const Duration(milliseconds: 500));
    expect(tasks.openedRoutines, ['mail']);
    expect(tasks.opened, isEmpty);
  });

  // «Правки» of the feed of a task, for a session (task 453).
  testWidgets('under a message after which the session changed something is '
      'the way to its changes', (tester) async {
    final said = [
      for (final (index, (kind, text)) in const [
        (ConversationEntryKind.prompt, 'do it'),
        (ConversationEntryKind.answer, 'done'),
        (ConversationEntryKind.prompt, 'thanks'),
        (ConversationEntryKind.answer, 'welcome'),
      ].indexed)
        ConversationEntry(
          kind: kind,
          text: text,
          at: DateTime.utc(2026, 12, 24, 10, index),
          place: 70 + index,
        ),
    ];
    AgentSession of({int? changes = 3, String state = 'idleInferred'}) =>
        AgentSession.fromJson({
          ...agentSessionJson(state: state),
          'conversation': {'key': 'claude:changed', 'length': 4},
          'changes': changes,
        });
    final asked = <String>[];
    final opened = <(String, int?)>[];
    var after = {70: 5};
    var fails = true;
    final own =
        ConsoleLinks(
            opener: opener,
            home: '/tmp',
            hostNames: const {},
            note: (_) {},
            beep: () {},
          )
          ..sessionChangedAfter = (key) async {
            asked.add(key);
            if (fails) throw StateError('no helper');
            return after;
          }
          ..sessionChanges = (key, {from, packet}) => opened.add((key, from));
    Finder word(int place) =>
        find.byKey(ValueKey('conversation-changes-$place'));

    await show(tester, said: said, of: of(), ownLinks: own);
    final page = conversationPage(said, time: (_) => '');
    final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(pointer.removePointer);
    await pointer.addPointer(location: const Offset(-10, -10));
    Future<void> over(int entry) async {
      final view = tester.state<MdGridViewState>(find.byType(MdGridView));
      final grid = tester.getRect(find.byType(MdGridView));
      final span = view.linesBetween(
        page.frames[entry].start,
        entry + 1 < said.length ? page.frames[entry + 1].start : null,
      )!;
      await pointer.moveTo(Offset(grid.left + 80, grid.top + span.top + 5));
      await tester.pump();
      await tester.pump();
    }

    // The helper did not answer: asked again as the pointer comes.
    fails = false;
    await over(0);
    expect(asked, ['claude-changed', 'claude-changed']);
    expect(word(70), findsOneWidget);
    // The word stands in the blank line, and the way to it keeps it.
    await pointer.moveTo(tester.getCenter(word(70)));
    await tester.pump();
    expect(word(70), findsOneWidget);
    await pointer.down(tester.getCenter(word(70)));
    await pointer.up();
    await tester.pump();
    expect(opened, [('claude-changed', 5)]);
    await over(1);
    expect(word(70), findsNothing, reason: "an answer is not the owner's");
    await over(2);
    expect(word(72), findsNothing, reason: 'nothing changed after it');

    // A boundary more, and the end of a turn, ask it anew.
    after = {70: 5, 72: 6};
    await show(tester, said: said, of: of(changes: 4), ownLinks: own);
    await over(2);
    expect(word(72), findsOneWidget);
    expect(asked, hasLength(3));
    await show(
      tester,
      said: said,
      of: of(changes: 4, state: 'activeInferred'),
      ownLinks: own,
    );
    expect(asked, hasLength(3));
    await show(tester, said: said, of: of(changes: 4), ownLinks: own);
    expect(asked, hasLength(4));

    // Asleep, the session has them still.
    await show(
      tester,
      said: said,
      of: UnloadedSession.fromJson({
        ...unloadedSessionJson(
          conversation: {'key': 'claude:changed', 'length': 4},
        ),
        'changes': 5,
      }).asRow,
      ownLinks: own,
    );
    expect(asked, hasLength(5));
    await over(2);
    expect(word(72), findsOneWidget);

    // A drag that selects has the page to itself.
    await over(2);
    await pointer.down(tester.getRect(find.byType(MdGridView)).center);
    await pointer.moveBy(const Offset(60, 10));
    await tester.pump();
    expect(word(72), findsNothing);
    await pointer.up();
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets("a packet of the owner's comments on the changes is one line, "
      'and a press on it opens them', (tester) async {
    final said = [
      ConversationEntry(
        kind: ConversationEntryKind.prompt,
        text:
            'Saqlume: the owner sent 3 comments on your changes k3f9x2ab, '
            'packet 2. Answer each with answer_comments.\n\nWhy two?',
        at: DateTime.utc(2026, 12, 24, 10),
        place: 70,
      ),
      ConversationEntry(
        kind: ConversationEntryKind.answer,
        text: 'done',
        at: DateTime.utc(2026, 12, 24, 10, 1),
        place: 71,
      ),
    ];
    final opened = <(String, int?, SessionPacket?)>[];
    final own =
        ConsoleLinks(
            opener: opener,
            home: '/tmp',
            hostNames: const {},
            note: (_) {},
            beep: () {},
          )
          ..sessionChanges = (key, {from, packet}) =>
              opened.add((key, from, packet));
    await show(
      tester,
      said: said,
      ownLinks: own,
      of: AgentSession.fromJson({
        ...agentSessionJson(state: 'idleInferred'),
        'conversation': {'key': 'claude:changed', 'length': 2},
        'changes': 1,
      }),
    );
    expect(
      mdGridDrawn(tester, find.byType(MdGridView)).join('\n'),
      allOf(
        contains('3 комментария к изменениям'),
        isNot(contains('Why two?')),
      ),
    );
    final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(pointer.removePointer);
    await pointer.addPointer(location: const Offset(-10, -10));
    final view = tester.state<MdGridViewState>(find.byType(MdGridView));
    final grid = tester.getRect(find.byType(MdGridView));
    final span = view.linesBetween(0, null)!;
    await pointer.moveTo(Offset(grid.left + 80, grid.top + span.top + 5));
    await tester.pump();
    await tester.pump();
    final press = find.byKey(const ValueKey('conversation-packet-70'));
    await pointer.moveTo(tester.getCenter(press));
    await tester.pump();
    await pointer.down(tester.getCenter(press));
    await pointer.up();
    await tester.pump();
    expect(opened, [('claude-changed', null, (record: 'k3f9x2ab', number: 2))]);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets("a task's number stands as a link, the number alone, ⌘-click "
      'opens it', (tester) async {
    final said = [
      ConversationEntry(
        kind: ConversationEntryKind.answer,
        text: 'see #3 and #4',
        at: DateTime.utc(2026, 11, 12, 10),
      ),
    ];
    final tasks = _Tasks({3: 'Heading'});
    await show(tester, said: said, of: ofTasks, trackerTasks: tasks);
    MdGridView shownGrid() =>
        tester.widget<MdGridView>(find.byType(MdGridView));
    String? link(int number) => shownGrid().numbers?.target(number);
    // The words as written; the page's Markdown links a number the tracker
    // has, not one it does not.
    expect(shownGrid().text, 'see #3 and #4');
    expect(link(3), 'saqlume-task:3');
    expect(link(4), isNull);

    final view = tester.state<MdGridViewState>(find.byType(MdGridView));
    final grid = tester.getRect(find.byType(MdGridView));
    final cell = mdGridUnder(tester, find.byType(MdGridView)).cellSize;
    final page = conversationPage(said, time: (_) => '');
    final words = view.linesBetween(page.frames[0].start, null)!;
    // On «#3», after «see ».
    final at = Offset(
      grid.left + (MdFrame.lead + 5.5) * cell.width,
      grid.top + words.top + cell.height / 2,
    );
    await tester.tapAt(at, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 500));
    expect(tasks.opened, isEmpty);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.tapAt(at, kind: PointerDeviceKind.mouse);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump(const Duration(milliseconds: 500));
    expect(tasks.opened, [3]);

    // A title changed: the link stays the number alone.
    final numbers = shownGrid().numbers;
    tasks.retitle(3, 'Another');
    await tester.pump();
    expect(shownGrid().text, 'see #3 and #4');
    expect(link(3), 'saqlume-task:3');
    // A number the tracker comes to know is made a link at once.
    tasks.retitle(4, 'Other');
    await tester.pump();
    expect(shownGrid().text, 'see #3 and #4');
    expect(link(4), 'saqlume-task:4');
    expect(shownGrid().numbers, isNot(numbers));
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  // Task 527: another project's name before the number.
  testWidgets('a ⌘-click on tez #41 opens the task of that project', (
    tester,
  ) async {
    final said = [
      ConversationEntry(
        kind: ConversationEntryKind.answer,
        text: 'see tez #41 now',
        at: DateTime.utc(2026, 11, 12, 10),
      ),
    ];
    final tasks = _Tasks({41: 'The own one'})
      ..names = [
        MdLinkName(
          'tez',
          own: false,
          target: (number) => trackerTaskAddress(number, project: '/w/tez'),
        ),
      ];
    await show(tester, said: said, of: ofTasks, trackerTasks: tasks);
    final view = tester.state<MdGridViewState>(find.byType(MdGridView));
    final grid = tester.getRect(find.byType(MdGridView));
    final cell = mdGridUnder(tester, find.byType(MdGridView)).cellSize;
    final page = conversationPage(said, time: (_) => '');
    final words = view.linesBetween(page.frames[0].start, null)!;
    // On the name, «tez», after «see »: the link is the name too.
    final at = Offset(
      grid.left + (MdFrame.lead + 5.5) * cell.width,
      grid.top + words.top + cell.height / 2,
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.tapAt(at, kind: PointerDeviceKind.mouse);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump(const Duration(milliseconds: 500));
    expect(tasks.elsewhere, [('/w/tez', const TrackerNumber(41))]);
    expect(tasks.opened, isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  // «в TT-3342 номера задач вывелись в Беседу без ссылок» (the owner,
  // 2026-12-26).
  testWidgets('a ⌘-click on a number in backticks opens its task', (
    tester,
  ) async {
    final said = [
      ConversationEntry(
        kind: ConversationEntryKind.answer,
        text: 'see `#41` now',
        at: DateTime.utc(2026, 11, 12, 10),
      ),
    ];
    final tasks = _Tasks({41: 'The own one'});
    await show(tester, said: said, of: ofTasks, trackerTasks: tasks);
    final view = tester.state<MdGridViewState>(find.byType(MdGridView));
    final grid = tester.getRect(find.byType(MdGridView));
    final cell = mdGridUnder(tester, find.byType(MdGridView)).cellSize;
    final page = conversationPage(said, time: (_) => '');
    final words = view.linesBetween(page.frames[0].start, null)!;
    // On the number, after «see »: the backticks are not drawn.
    final at = Offset(
      grid.left + (MdFrame.lead + 5.5) * cell.width,
      grid.top + words.top + cell.height / 2,
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.tapAt(at, kind: PointerDeviceKind.mouse);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump(const Duration(milliseconds: 500));
    expect(tasks.opened, [41]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  // The owner's task 86: «сессия может в своём ответе сослаться на файл из
  // своей задачи. но этот файл не открывается по нажатию, saqlume не
  // находит его».
  group("a file of the task the session holds", () {
    /// A project on disk with a worktree, the session's, and two tasks'
    /// `requirements.md` in its tracker, which git leaves out of the
    /// worktree: [task]'s of an epic, the session's, and another's a level
    /// higher. `docs/design.md` lies in the main checkout alone.
    ({String main, String worktree, String task}) tree() {
      final root = Directory.systemTemp.createTempSync('task-file-').path;
      addTearDown(() => Directory(root).deleteSync(recursive: true));
      final main = '$root/app';
      final worktree = '$main/.claude/worktrees/w';
      final task = '$main/.saqlume/tracker/207-epic/160-task';
      for (final folder in [
        '$main/.git/worktrees/w',
        '$main/docs',
        worktree,
        task,
        '$main/.saqlume/tracker/1-other',
      ]) {
        Directory(folder).createSync(recursive: true);
      }
      File('$worktree/.git')
          .writeAsStringSync('gitdir: $main/.git/worktrees/w\n');
      File('$task/requirements.md').writeAsStringSync('# Mine\n');
      File('$main/.saqlume/tracker/1-other/requirements.md')
          .writeAsStringSync('# Not\n');
      File('$main/docs/design.md').writeAsStringSync('# Design\n');
      return (main: main, worktree: worktree, task: task);
    }

    /// The page of [text], an answer of a session in [worktree] holding
    /// [task], task 160, or the tasks [held], or [heldTasks] whole; what a
    /// Command-click at [column] of the answer's [line] opens, added to as
    /// it opens more.
    /// [beep] hears the beep of a click that opens nothing; [right], the
    /// right button's press instead of the Command-click. [madeLinks] is
    /// told the links the page opens with, for a case to show it again.
    Future<List<Uri>> cmdClick(
      WidgetTester tester,
      String text, {
      required String worktree,
      required String task,
      List<MdTaskFolder>? held,
      HeldTasks? heldTasks,
      required int line,
      required int column,
      void Function()? beep,
      bool right = false,
      void Function(ConsoleLinks links)? madeLinks,
    }) async {
      final opener = _Opener();
      final own = ConsoleLinks(
        opener: opener,
        home: '/nonexistent-home',
        hostNames: const {},
        note: (_) {},
        beep: beep ?? () => fail('beeped'),
        find: (root, tail) async => findInProjectNow(root, tail),
      );
      madeLinks?.call(own);
      final said = [
        ConversationEntry(
          kind: ConversationEntryKind.answer,
          text: text,
          at: DateTime.utc(2026, 12, 4, 10, 43),
        ),
      ];
      final of = AgentSession.fromJson({
        ...agentSessionJson(state: 'idleInferred', cwd: worktree),
        'conversation': {'key': 'claude:task-file', 'length': 1},
      });
      await show(
        tester,
        said: said,
        of: of,
        ownLinks: own,
        heldTasks: heldTasks ?? _Held(held ?? [(number: 160, folder: task)]),
      );
      final view = tester.state<MdGridViewState>(find.byType(MdGridView));
      final grid = tester.getRect(find.byType(MdGridView));
      final cell = mdGridUnder(tester, find.byType(MdGridView)).cellSize;
      final page = conversationPage(said, time: (_) => '');
      final words = view.linesBetween(page.frames[0].start, null)!;
      final at = Offset(
        grid.left + (MdFrame.lead + column + 0.5) * cell.width,
        grid.top + words.top + (line + 0.5) * cell.height,
      );
      if (right) {
        await tester.tapAt(
          at,
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryButton,
        );
      } else {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.tapAt(at, kind: PointerDeviceKind.mouse);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      }
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 500));
      return opener.opened;
    }

    // The words are a session's of 2026-12-04, in a worktree, right after
    // `put_file` laid `requirements.md` in its task's folder. The search of
    // the main checkout stopped at the shallowest task with such a file: a
    // task of an epic lies a level deeper and was never offered, and
    // another task's file opened in its place.
    testWidgets('named alone, it opens from the folder of the task', (
      tester,
    ) async {
      final (:main, :worktree, :task) = tree();
      expect(
        await cmdClick(
          tester,
          'требования лежат в задаче файлом `requirements.md`.',
          worktree: worktree,
          task: task,
          // Shown without its backticks on the second line: the time of the
          // answer takes the first one's end.
          line: 1,
          column: 'файлом '.length + 3,
        ),
        [Uri.file('$task/requirements.md')],
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    // The session's folder was asked first, and the project's own
    // `requirements.md` opened in the place of the task's (codex's review of
    // task 86, finding 1).
    testWidgets("named alone, it opens from the task's folder before the "
        "session's", (tester) async {
      final (:main, :worktree, :task) = tree();
      File('$worktree/requirements.md').writeAsStringSync('# Project\n');
      expect(
        await cmdClick(
          tester,
          'требования лежат в задаче файлом `requirements.md`.',
          worktree: worktree,
          task: task,
          line: 1,
          column: 'файлом '.length + 3,
        ),
        [Uri.file('$task/requirements.md')],
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets("a path with folders opens from the session's folder before "
        "the task's", (tester) async {
      final (:main, :worktree, :task) = tree();
      Directory('$task/docs').createSync();
      File('$task/docs/design.md').writeAsStringSync('# Not\n');
      Directory('$worktree/docs').createSync();
      File('$worktree/docs/design.md').writeAsStringSync('# Design\n');
      expect(
        await cmdClick(
          tester,
          'см. `docs/design.md`',
          worktree: worktree,
          task: task,
          line: 0,
          column: 'см. '.length + 2,
        ),
        [Uri.file('$worktree/docs/design.md')],
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    // `put_file` takes a name with no extension; the words in backticks were
    // asked of the session's folder alone, and no pattern takes such a name
    // for a path (codex's review of task 86, finding 2).
    testWidgets('named alone in backticks with no extension, it opens', (
      tester,
    ) async {
      final (:main, :worktree, :task) = tree();
      File('$task/REVIEWREADME').writeAsStringSync('review\n');
      expect(
        await cmdClick(
          tester,
          '`REVIEWREADME` лежит в задаче',
          worktree: worktree,
          task: task,
          line: 0,
          column: 3,
        ),
        [Uri.file('$task/REVIEWREADME')],
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    // A task's folder is no session's: `../neighbor.md` from it named the
    // file beside it, its epic's, and it opened (codex's review of task 86,
    // finding 3). Nothing of the name is the session's, and the click beeps.
    testWidgets("nothing out of the task's folder opens from it", (
      tester,
    ) async {
      final (:main, :worktree, :task) = tree();
      File('$main/.saqlume/tracker/207-epic/neighbor.md')
          .writeAsStringSync('# N\n');
      var beeps = 0;
      expect(
        await cmdClick(
          tester,
          'см. [neighbor](../neighbor.md)',
          worktree: worktree,
          task: task,
          line: 0,
          column: 'см. '.length + 2,
          beep: () => beeps++,
        ),
        isEmpty,
      );
      expect(beeps, 1);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    // A Markdown link's relative address was made whole from the session's
    // folder, a worktree, and was read nowhere else: the main checkout and
    // the task's folder a bare path is read from were not asked.
    testWidgets('a link with a relative address is read as a bare path', (
      tester,
    ) async {
      final (:main, :worktree, :task) = tree();
      const text =
          'см. [design.md](docs/design.md) и [requirements.md](requirements.md)';
      expect(
        await cmdClick(
          tester,
          text,
          worktree: worktree,
          task: task,
          line: 0,
          column: 'см. '.length + 2,
        ),
        [Uri.file('$main/docs/design.md')],
      );
      expect(
        await cmdClick(
          tester,
          text,
          worktree: worktree,
          task: task,
          // On the second line: the time takes the first one's end.
          line: 1,
          column: 3,
        ),
        [Uri.file('$task/requirements.md')],
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    // The owner, 2026-12-08: «#86 при нескольких задачах показывай меню
    // выбора». An epic's lead holds a dozen tasks, several of them with a
    // `review-1.md`, and a Command-click opened the first held's without a
    // word.
    group('in two tasks', () {
      /// [tree] with a second task, 161, beside [task], each with a
      /// `review-1.md` of its own; [inBoth] false, the second's alone.
      ({String worktree, String task, String other, List<MdTaskFolder> held})
      twoTasks({bool inBoth = true}) {
        final (:main, :worktree, :task) = tree();
        final other = '$main/.saqlume/tracker/207-epic/161-task';
        Directory(other).createSync(recursive: true);
        if (inBoth) File('$task/review-1.md').writeAsStringSync('# 160\n');
        File('$other/review-1.md').writeAsStringSync('# 161\n');
        return (
          worktree: worktree,
          task: task,
          other: other,
          held: [(number: 160, folder: task), (number: 161, folder: other)],
        );
      }

      const text = '`review-1.md` лежит в задаче';
      final first = find.text('#160 review-1.md');
      final second = find.text('#161 review-1.md');

      testWidgets('a ⌘-click offers them in the order of the tasks, and '
          "the one chosen opens its task's file", (tester) async {
        final (:worktree, :task, :other, :held) = twoTasks();
        final opened = await cmdClick(
          tester,
          text,
          worktree: worktree,
          task: task,
          held: held,
          line: 0,
          column: 3,
        );
        expect(opened, isEmpty);
        expect(first, findsOneWidget);
        expect(second, findsOneWidget);
        expect(tester.getRect(first).top, lessThan(tester.getRect(second).top));

        await tester.tap(second);
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 500));
        expect(opened, [Uri.file('$other/review-1.md')]);
        expect(first, findsNothing);
        expect(second, findsNothing);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('Escape opens none', (tester) async {
        final (:worktree, :task, :other, :held) = twoTasks();
        final opened = await cmdClick(
          tester,
          text,
          worktree: worktree,
          task: task,
          held: held,
          line: 0,
          column: 3,
        );
        expect(second, findsOneWidget);
        // The menu has the keys: the page under it would take Escape for
        // its own.
        String? focused() => FocusManager.instance.primaryFocus?.debugLabel;
        expect(focused(), contains('#160 review-1.md'));

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        // And gives them back.
        expect(focused(), 'markdown grid');
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 500));
        expect(first, findsNothing);
        expect(second, findsNothing);
        expect(opened, isEmpty);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('a press elsewhere opens none', (tester) async {
        final (:worktree, :task, :other, :held) = twoTasks();
        final opened = await cmdClick(
          tester,
          text,
          worktree: worktree,
          task: task,
          held: held,
          line: 0,
          column: 3,
        );
        expect(second, findsOneWidget);

        final page = tester.getRect(find.byType(MdGridView));
        await tester.tapAt(
          page.bottomRight - const Offset(40, 40),
          kind: PointerDeviceKind.mouse,
        );
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 500));
        expect(first, findsNothing);
        expect(second, findsNothing);
        expect(opened, isEmpty);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      // The menu stays open while the world changes; the item chosen asked
      // nothing again, and its folder went to the project's search, which
      // opened another file of the name (codex's review of task 86's menu,
      // finding 1).
      testWidgets('the file gone from the task chosen, nothing opens', (
        tester,
      ) async {
        final (:worktree, :task, :other, :held) = twoTasks();
        var beeps = 0;
        final opened = await cmdClick(
          tester,
          text,
          worktree: worktree,
          task: task,
          held: held,
          line: 0,
          column: 3,
          beep: () => beeps++,
        );
        expect(second, findsOneWidget);
        File('$other/review-1.md').deleteSync();
        // The project's own, which the search would find.
        File('${Directory(worktree).parent.parent.parent.path}/review-1.md')
            .writeAsStringSync('# Project\n');

        await tester.tap(second);
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 500));
        expect(opened, isEmpty);
        expect(beeps, 1);
        expect(find.textContaining('review-1.md'), findsNothing);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('the task chosen let go, nothing opens', (tester) async {
        final (:worktree, :task, :other, :held) = twoTasks();
        var beeps = 0;
        final opened = await cmdClick(
          tester,
          text,
          worktree: worktree,
          task: task,
          held: held,
          line: 0,
          column: 3,
          beep: () => beeps++,
        );
        expect(second, findsOneWidget);
        // The session let task 161 go while the menu was open.
        held.removeLast();

        await tester.tap(second);
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 500));
        expect(opened, isEmpty);
        expect(beeps, 1);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      // Before the menu a path with folders opened from the first task that
      // has it (codex's review of task 86's menu, finding 2).
      testWidgets('a path with folders in both opens from the first at once', (
        tester,
      ) async {
        final (:worktree, :task, :other, :held) = twoTasks();
        for (final folder in [task, other]) {
          Directory('$folder/sub').createSync();
          File('$folder/sub/review-1.md').writeAsStringSync('# Sub\n');
        }
        final opened = await cmdClick(
          tester,
          '`sub/review-1.md` лежит в задаче',
          worktree: worktree,
          task: task,
          held: held,
          line: 0,
          column: 3,
        );
        expect(opened, [Uri.file('$task/sub/review-1.md')]);
        expect(find.text('#161 sub/review-1.md'), findsNothing);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      // The menu stood over other words once the page scrolled under it
      // (codex's review of task 86's menu, finding 3).
      testWidgets('a scroll of the page closes the menu, opening none', (
        tester,
      ) async {
        final (:worktree, :task, :other, :held) = twoTasks();
        const lines = 40;
        final opened = await cmdClick(
          tester,
          '${[for (var i = 0; i < lines; i++) '- строка $i'].join('\n')}'
          '\n\n$text',
          worktree: worktree,
          task: task,
          held: held,
          line: lines + 1,
          column: 3,
        );
        expect(second, findsOneWidget);

        final page = tester.getRect(find.byType(MdGridView));
        tester.binding.handlePointerEvent(
          PointerScrollEvent(
            position: page.bottomRight - const Offset(40, 40),
            scrollDelta: const Offset(0, -60),
          ),
        );
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 500));
        expect(first, findsNothing);
        expect(second, findsNothing);
        expect(opened, isEmpty);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      // The right button's menu offered the first task's file without a
      // word, as a Command-click opened it before its menu (proposal 86/3
      // of task 86's review).
      testWidgets("the right button offers a task each, and the item chosen "
          "under one does it to that task's file", (tester) async {
        final (:worktree, :task, :other, :held) = twoTasks();
        final opened = await cmdClick(
          tester,
          text,
          worktree: worktree,
          task: task,
          held: held,
          line: 0,
          column: 3,
          right: true,
        );
        expect(first, findsOneWidget);
        expect(second, findsOneWidget);
        expect(tester.getRect(first).top, lessThan(tester.getRect(second).top));
        expect(find.text('Открыть в редакторе кода'), findsNothing);

        await tester.tap(second);
        await tester.pump(const Duration(milliseconds: 500));
        await tester.tap(find.text('Открыть в редакторе кода'));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 500));
        expect(opened, [Uri.file('$other/review-1.md')]);
        expect(second, findsNothing);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets("the right button's task let go, its file's item does "
          'nothing', (tester) async {
        final (:worktree, :task, :other, :held) = twoTasks();
        var beeps = 0;
        final opened = await cmdClick(
          tester,
          text,
          worktree: worktree,
          task: task,
          held: held,
          line: 0,
          column: 3,
          beep: () => beeps++,
          right: true,
        );
        await tester.tap(second);
        await tester.pump(const Duration(milliseconds: 500));
        // The session let task 161 go while the menu was open.
        held.removeLast();

        await tester.tap(find.text('Открыть в редакторе кода'));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 500));
        expect(opened, isEmpty);
        expect(beeps, 1);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets("in one of them, the right button offers its file's items "
          'at once', (tester) async {
        final (:worktree, :task, :other, :held) = twoTasks(inBoth: false);
        final opened = await cmdClick(
          tester,
          text,
          worktree: worktree,
          task: task,
          held: held,
          line: 0,
          column: 3,
          right: true,
        );
        expect(second, findsNothing);
        await tester.tap(find.text('Открыть в редакторе кода'));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 500));
        expect(opened, [Uri.file('$other/review-1.md')]);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('in one of them, it opens at once', (tester) async {
        final (:worktree, :task, :other, :held) = twoTasks(inBoth: false);
        final opened = await cmdClick(
          tester,
          text,
          worktree: worktree,
          task: task,
          held: held,
          line: 0,
          column: 3,
        );
        expect(opened, [Uri.file('$other/review-1.md')]);
        expect(second, findsNothing);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
    });

    // The second review of task 182, finding 1: the snapshot of an archived
    // task the session closed comes once the helper laid it out, after the
    // first look. With two `review.md`, the session's and the snapshot's,
    // the first Command-click opened the session's, the second the
    // snapshot's. A Command-click waits for the folders coming.
    group("a task's folder still coming", () {
      const text = '`review.md` лежит в задаче';

      /// [tree] with `review.md` in the session's folder and in the
      /// snapshot of task 118, which comes [comes] after the press.
      ({String worktree, String task, String snapshot, _LateHeld held}) coming({
        Duration comes = const Duration(milliseconds: 200),
      }) {
        final (:main, :worktree, :task) = tree();
        final snapshot = '${Directory(main).parent.path}/cache/118-c118';
        Directory(snapshot).createSync(recursive: true);
        File('$snapshot/review.md').writeAsStringSync('# 118\n');
        File('$worktree/review.md').writeAsStringSync('# Session\n');
        return (
          worktree: worktree,
          task: task,
          snapshot: snapshot,
          held: _LateHeld(
            late: [(number: 118, folder: snapshot)],
            comes: comes,
          ),
        );
      }

      testWidgets("the first ⌘-click opens the task's file, not the "
          "session's", (tester) async {
        final (:worktree, :task, :snapshot, :held) = coming();
        final opened = await cmdClick(
          tester,
          text,
          worktree: worktree,
          task: task,
          heldTasks: held,
          line: 0,
          column: 3,
        );
        expect(opened, [Uri.file('$snapshot/review.md')]);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('with a held task of the name, the menu offers both', (
        tester,
      ) async {
        final (:worktree, :task, :snapshot, held: _) = coming();
        File('$task/review.md').writeAsStringSync('# 160\n');
        final opened = await cmdClick(
          tester,
          text,
          worktree: worktree,
          task: task,
          heldTasks: _LateHeld(
            now: [(number: 160, folder: task)],
            late: [(number: 118, folder: snapshot)],
            comes: const Duration(milliseconds: 200),
          ),
          line: 0,
          column: 3,
        );
        expect(opened, isEmpty);
        expect(find.text('#160 review.md'), findsOneWidget);
        expect(find.text('#118 review.md'), findsOneWidget);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('the page scrolled while it waits, no menu comes', (
        tester,
      ) async {
        final (:worktree, :task, :snapshot, held: _) = coming();
        File('$task/review.md').writeAsStringSync('# 160\n');
        const lines = 40;
        final opened = await cmdClick(
          tester,
          '${[for (var i = 0; i < lines; i++) '- строка $i'].join('\n')}'
          '\n\n$text',
          worktree: worktree,
          task: task,
          heldTasks: _LateHeld(
            now: [(number: 160, folder: task)],
            late: [(number: 118, folder: snapshot)],
            comes: const Duration(seconds: 2),
          ),
          line: lines + 1,
          column: 3,
        );
        expect(opened, isEmpty, reason: 'still waiting');
        final page = tester.getRect(find.byType(MdGridView));
        tester.binding.handlePointerEvent(
          PointerScrollEvent(
            position: page.bottomRight - const Offset(40, 40),
            scrollDelta: const Offset(0, -60),
          ),
        );
        await tester.pump(const Duration(seconds: 2));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.text('#160 review.md'), findsNothing);
        expect(find.text('#118 review.md'), findsNothing);
        expect(opened, isEmpty);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('the view gone while it waits, nothing opens', (
        tester,
      ) async {
        final (:worktree, :task, :snapshot, held: _) = coming();
        final opened = await cmdClick(
          tester,
          text,
          worktree: worktree,
          task: task,
          heldTasks: _LateHeld(
            late: [(number: 118, folder: snapshot)],
            comes: const Duration(seconds: 2),
          ),
          line: 0,
          column: 3,
        );
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 2));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 500));
        expect(opened, isEmpty);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('a folder that does not come in time is read without', (
        tester,
      ) async {
        final (:worktree, :task, :snapshot, held: _) = coming();
        final opened = await cmdClick(
          tester,
          text,
          worktree: worktree,
          task: task,
          heldTasks: _LateHeld(
            late: [(number: 118, folder: snapshot)],
            comes: const Duration(seconds: 30),
          ),
          line: 0,
          column: 3,
        );
        expect(opened, isEmpty, reason: 'still waiting');
        await tester.pump(taskFoldersWaitLimit);
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 500));
        expect(opened, [Uri.file('$worktree/review.md')]);
        // The folder's timer, which the case does not wait for.
        await tester.pump(const Duration(seconds: 30));
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      // The third review of task 182, finding 1: `/clear` in the same view
      // while a Command-click waited, and the click opened the next
      // conversation's `review.md`, a task's it holds.
      testWidgets('another conversation in the same view lets the press go', (
        tester,
      ) async {
        final (:worktree, :task, :snapshot, held: _) = coming();
        final next = '${Directory(task).parent.path}/300-next';
        Directory(next).createSync(recursive: true);
        File('$next/review.md').writeAsStringSync('# 300\n');
        late ConsoleLinks own;
        final opened = await cmdClick(
          tester,
          text,
          worktree: worktree,
          task: task,
          heldTasks: _LateHeld(
            late: [(number: 118, folder: snapshot)],
            comes: const Duration(seconds: 2),
          ),
          line: 0,
          column: 3,
          madeLinks: (links) => own = links,
        );
        expect(opened, isEmpty, reason: 'still waiting');

        await show(
          tester,
          said: [
            ConversationEntry(
              kind: ConversationEntryKind.answer,
              text: text,
              at: DateTime.utc(2026, 12, 4, 10, 43),
            ),
          ],
          of: AgentSession.fromJson({
            ...agentSessionJson(state: 'idleInferred', cwd: worktree),
            'conversation': {'key': 'claude:next', 'length': 1},
          }),
          ownLinks: own,
          heldTasks: _Held([(number: 300, folder: next)]),
        );
        await tester.pump(const Duration(seconds: 2));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 500));
        expect(opened, isEmpty);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('Escape while a Command-click waits, nothing opens', (
        tester,
      ) async {
        final (:worktree, :task, :snapshot, held: _) = coming();
        final opened = await cmdClick(
          tester,
          text,
          worktree: worktree,
          task: task,
          heldTasks: _LateHeld(
            late: [(number: 118, folder: snapshot)],
            comes: const Duration(seconds: 2),
          ),
          line: 0,
          column: 3,
        );
        expect(opened, isEmpty, reason: 'still waiting');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump(const Duration(seconds: 2));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 500));
        expect(opened, isEmpty);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('Escape while the right button waits, no menu comes', (
        tester,
      ) async {
        final (:worktree, :task, :snapshot, held: _) = coming();
        File('$task/review.md').writeAsStringSync('# 160\n');
        await cmdClick(
          tester,
          text,
          worktree: worktree,
          task: task,
          heldTasks: _LateHeld(
            now: [(number: 160, folder: task)],
            late: [(number: 118, folder: snapshot)],
            comes: const Duration(seconds: 2),
          ),
          line: 0,
          column: 3,
          right: true,
        );
        expect(find.text('Открыть в редакторе кода'), findsNothing);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump(const Duration(seconds: 2));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.text('#160 review.md'), findsNothing);
        expect(find.text('#118 review.md'), findsNothing);
        expect(find.text('Открыть в редакторе кода'), findsNothing);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      // The third review of task 182: the right button's menu was laid out
      // at the press, and offered the session's file of the name while the
      // snapshot's was coming.
      testWidgets("the right button offers the task's file, not the "
          "session's", (tester) async {
        final (:worktree, :task, :snapshot, :held) = coming();
        final opened = await cmdClick(
          tester,
          text,
          worktree: worktree,
          task: task,
          heldTasks: held,
          line: 0,
          column: 3,
          right: true,
        );
        await tester.tap(find.text('Открыть в редакторе кода'));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 500));
        expect(opened, [Uri.file('$snapshot/review.md')]);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('with a held task of the name, the right button offers '
          'both', (tester) async {
        final (:worktree, :task, :snapshot, held: _) = coming();
        File('$task/review.md').writeAsStringSync('# 160\n');
        await cmdClick(
          tester,
          text,
          worktree: worktree,
          task: task,
          heldTasks: _LateHeld(
            now: [(number: 160, folder: task)],
            late: [(number: 118, folder: snapshot)],
            comes: const Duration(milliseconds: 200),
          ),
          line: 0,
          column: 3,
          right: true,
        );
        expect(find.text('#160 review.md'), findsOneWidget);
        expect(find.text('#118 review.md'), findsOneWidget);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('the page scrolled while the right button waits, no menu '
          'comes', (tester) async {
        final (:worktree, :task, :snapshot, held: _) = coming();
        File('$task/review.md').writeAsStringSync('# 160\n');
        const lines = 40;
        await cmdClick(
          tester,
          '${[for (var i = 0; i < lines; i++) '- строка $i'].join('\n')}'
          '\n\n$text',
          worktree: worktree,
          task: task,
          heldTasks: _LateHeld(
            now: [(number: 160, folder: task)],
            late: [(number: 118, folder: snapshot)],
            comes: const Duration(seconds: 2),
          ),
          line: lines + 1,
          column: 3,
          right: true,
        );
        expect(find.text('Открыть в редакторе кода'), findsNothing);
        final page = tester.getRect(find.byType(MdGridView));
        tester.binding.handlePointerEvent(
          PointerScrollEvent(
            position: page.bottomRight - const Offset(40, 40),
            scrollDelta: const Offset(0, -60),
          ),
        );
        await tester.pump(const Duration(seconds: 2));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.text('#160 review.md'), findsNothing);
        expect(find.text('#118 review.md'), findsNothing);
        expect(find.text('Открыть в редакторе кода'), findsNothing);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      // The menu a search found after the wait is no press's: the next
      // press on the page closes it, as it closes any.
      testWidgets("the right button's search after the wait, the next press "
          'closes its menu', (tester) async {
        final (:worktree, :task, snapshot: _, :held) = coming();
        await cmdClick(
          tester,
          '`design.md` лежит в проекте',
          worktree: worktree,
          task: task,
          heldTasks: held,
          line: 0,
          column: 3,
          right: true,
        );
        final item = find.text('Открыть в редакторе кода');
        expect(item, findsOneWidget);
        final page = tester.getRect(find.byType(MdGridView));
        await tester.tapAt(
          page.bottomRight - const Offset(40, 40),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(const Duration(milliseconds: 500));
        expect(item, findsNothing);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      // The third review of task 182: a name with no extension is a link
      // only when a task's folder holds it, and the snapshot's was not
      // told yet at the press.
      group('named in backticks with no extension', () {
        const text = '`REVIEWREADME` лежит в задаче';

        testWidgets('a ⌘-click opens it once its folder comes', (tester) async {
          final (:worktree, :task, :snapshot, :held) = coming();
          File('$snapshot/REVIEWREADME').writeAsStringSync('review\n');
          final opened = await cmdClick(
            tester,
            text,
            worktree: worktree,
            task: task,
            heldTasks: held,
            line: 0,
            column: 3,
          );
          expect(opened, [Uri.file('$snapshot/REVIEWREADME')]);
        }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

        testWidgets('the right button offers it once its folder comes', (
          tester,
        ) async {
          final (:worktree, :task, :snapshot, :held) = coming();
          File('$snapshot/REVIEWREADME').writeAsStringSync('review\n');
          final opened = await cmdClick(
            tester,
            text,
            worktree: worktree,
            task: task,
            heldTasks: held,
            line: 0,
            column: 3,
            right: true,
          );
          await tester.tap(find.text('Открыть в редакторе кода'));
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await tester.pump(const Duration(milliseconds: 500));
          expect(opened, [Uri.file('$snapshot/REVIEWREADME')]);
        }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

        testWidgets('words no folder holds open nothing and do not beep', (
          tester,
        ) async {
          final (:worktree, :task, snapshot: _, :held) = coming();
          final opened = await cmdClick(
            tester,
            text,
            worktree: worktree,
            task: task,
            heldTasks: held,
            line: 0,
            column: 3,
          );
          expect(opened, isEmpty);
          expect(find.byKey(const Key('console-file-search')), findsNothing);
        }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

        // In a table's cell, a ⌘-click on words that name nothing takes the
        // cell; it waits for the folders too, and takes it after.
        const table = 'см. таблицу\n\n| `REVIEWREADME` | y |\n|---|---|\n';

        testWidgets("in a cell, a ⌘-click opens it once its folder comes", (
          tester,
        ) async {
          final (:worktree, :task, :snapshot, :held) = coming();
          File('$snapshot/REVIEWREADME').writeAsStringSync('review\n');
          final opened = await cmdClick(
            tester,
            table,
            worktree: worktree,
            task: task,
            heldTasks: held,
            line: 3,
            column: 5,
          );
          expect(opened, [Uri.file('$snapshot/REVIEWREADME')]);
          expect(mdGridUnder(tester, find.byType(MdGridView)).cells, isEmpty);
        }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

        testWidgets('in a cell, words no folder holds take the cell after '
            'the wait', (tester) async {
          final (:worktree, :task, snapshot: _, :held) = coming();
          final opened = await cmdClick(
            tester,
            table,
            worktree: worktree,
            task: task,
            heldTasks: held,
            line: 3,
            column: 5,
          );
          expect(opened, isEmpty);
          expect(mdGridUnder(tester, find.byType(MdGridView)).cells, {
            (row: 0, column: 0),
          });
        }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
      });
    });
  });

  // In the owner's words too, as in the agent's: «номер задачи в промпте
  // в Беседе должен открывать задачу по Cmd-click как в ленте Беседы» (the
  // owner's task 295). Not in a picture's mark, «[Image #1]», nor in
  // a command, which is as typed (codex's review of task 159, finding 1).
  testWidgets("a task's number links in the owner's words and the agent's", (
    tester,
  ) async {
    final said = [
      ConversationEntry(
        kind: ConversationEntryKind.prompt,
        text: 'вижу [Image #3] и [Pasted text #3 +5 lines], возьми #3',
        at: DateTime.utc(2026, 11, 12, 10),
      ),
      ConversationEntry(
        kind: ConversationEntryKind.prompt,
        text: "!echo '#3'",
        at: DateTime.utc(2026, 11, 12, 10, 1),
      ),
      ConversationEntry(
        kind: ConversationEntryKind.answer,
        text: 'see #3',
        at: DateTime.utc(2026, 11, 12, 10, 2),
      ),
    ];
    final tasks = _Tasks({3: 'Heading'});
    await show(tester, said: said, of: ofTasks, trackerTasks: tasks);
    final grid = tester.widget<MdGridView>(find.byType(MdGridView));
    final doc = MdDoc.parse(
      grid.text,
      frames: grid.frames,
      numbers: grid.numbers,
    );
    final links = [
      for (var node = 0; node < doc.nodes.length; node++)
        for (final run in mdRuns(doc, node))
          if (run.target case final target?)
            (doc.nodes[node].start, '${run.text} $target'),
    ];
    expect(links.map((link) => link.$2), [
      '#3 saqlume-task:3',
      '#3 saqlume-task:3',
    ]);
    expect(grid.text.substring(links.first.$1), startsWith('вижу [Image #3]'));
    final numbered = <(int, int)>[];
    final page = conversationPage(said, time: (_) => '', numbered: numbered);
    final words = [
      for (final (start, end) in numbered) page.text.substring(start, end),
    ];
    expect(words, [
      'вижу [Image #3] и [Pasted text #3 +5 lines], возьми #3',
      'see #3',
    ]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  // Task 646: what the page says by itself is no words to quote.
  test('the page marks what nobody said', () {
    ConversationEntry entry(
      ConversationEntryKind kind,
      String text, {
      List<String> pictures = const [],
    }) => ConversationEntry(
      kind: kind,
      text: text,
      at: DateTime.utc(2026, 11, 12, 10),
      pictures: pictures,
    );
    final held = entry(ConversationEntryKind.prompt, 'позже');
    final entries = [
      entry(ConversationEntryKind.prompt, 'вопрос'),
      entry(ConversationEntryKind.answer, 'ответ'),
      entry(ConversationEntryKind.prompt, '', pictures: ['/tmp/a.png']),
      held,
    ];
    final page = conversationPage(
      entries,
      time: (_) => '',
      sent: {held},
      heldAside: {held: 'уйдёт через 3 с'},
      pictureRows: (_, _) => 3,
    );
    final doc = MdLayout(
      MdDoc.parse(page.text, frames: page.frames),
      look: MdLook.text,
      columns: 60,
    );
    final all = mdQuoted(doc, MdSelection(0, page.text.length));
    expect(all, '> вопрос\n>\n> ответ\n>\n> позже');
  });

  // «номер задачи в промпте в Беседе должен открывать задачу по Cmd-click
  // как в ленте Беседы» (the owner's task 295).
  testWidgets("a ⌘-click on a task's number in the owner's prompt opens it", (
    tester,
  ) async {
    final said = [
      ConversationEntry(
        kind: ConversationEntryKind.prompt,
        text: 'take #3',
        at: DateTime.utc(2026, 11, 12, 10),
      ),
    ];
    final tasks = _Tasks({3: 'Heading'});
    await show(tester, said: said, of: ofTasks, trackerTasks: tasks);
    final view = tester.state<MdGridViewState>(find.byType(MdGridView));
    final grid = tester.getRect(find.byType(MdGridView));
    final cell = mdGridUnder(tester, find.byType(MdGridView)).cellSize;
    final page = conversationPage(said, time: (_) => '');
    final words = view.linesBetween(page.frames[0].start, null)!;
    // On «#3», after «take ».
    final at = Offset(
      grid.left + (MdFrame.lead + 6.5) * cell.width,
      grid.top + words.top + cell.height / 2,
    );
    await tester.tapAt(at, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 500));
    expect(tasks.opened, isEmpty);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.tapAt(at, kind: PointerDeviceKind.mouse);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump(const Duration(milliseconds: 500));
    expect(tasks.opened, [3]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  // A fence the owner or the agent left open is closed with its own entry:
  // the page reads its entries as one Markdown text, and all under it was
  // code, its words plain and its numbers no links (the review of task
  // 295). `~~~` is closed by `~~~`, not by three backquotes.
  for (final (kind, opens) in [
    (ConversationEntryKind.prompt, '~~~sh'),
    (ConversationEntryKind.prompt, '```sh'),
    (ConversationEntryKind.answer, '~~~sh'),
    (ConversationEntryKind.failure, '~~~sh'),
  ]) {
    test('a fence left open in ${kind.name} «$opens» ends with its entry', () {
      final said = [
        ConversationEntry(
          kind: kind,
          text: '$opens\necho hi',
          at: DateTime.utc(2026, 11, 12, 10),
        ),
        ConversationEntry(
          kind: ConversationEntryKind.answer,
          text: 'see **#5**',
          at: DateTime.utc(2026, 11, 12, 10, 1),
        ),
        ConversationEntry(
          kind: ConversationEntryKind.prompt,
          text: 'возьми #5',
          at: DateTime.utc(2026, 11, 12, 10, 2),
        ),
      ];
      final numbered = <(int, int)>[];
      final page = conversationPage(said, time: (_) => '', numbered: numbered);
      bool numberedAt(int source) =>
          numbered.any((range) => range.$1 <= source && source < range.$2);
      final doc = MdDoc.parse(
        page.text,
        frames: page.frames,
        numbers: MdNumberLinks(
          (number) => 'saqlume-task:$number',
          at: numberedAt,
          key: page.text,
        ),
      );
      expect(
        [for (final node in doc.nodes) node.kind],
        [MdNodeKind.code, MdNodeKind.paragraph, MdNodeKind.paragraph],
      );
      expect(
        [
          for (var node = 1; node < doc.nodes.length; node++)
            for (final run in mdRuns(doc, node))
              if (run.target case final target?) '${run.text} $target',
        ],
        ['#5 saqlume-task:5', '#5 saqlume-task:5'],
      );
    });
  }

  testWidgets("without a tracker a task's number stays as it is", (
    tester,
  ) async {
    final said = [
      ConversationEntry(
        kind: ConversationEntryKind.answer,
        text: 'see #3',
        at: DateTime.utc(2026, 11, 12, 10),
      ),
    ];
    await show(tester, said: said, of: ofTasks);
    expect(tester.widget<MdGridView>(find.byType(MdGridView)).text, 'see #3');
    // Nor before its tracker is read.
    await show(
      tester,
      said: said,
      of: ofTasks,
      trackerTasks: _Tasks({3: 'Heading'}, read: false),
    );
    expect(tester.widget<MdGridView>(find.byType(MdGridView)).text, 'see #3');
  });

  // «при полностью раскрытой беседе после рестарта saqlume история
  // не загрузилась. после уменьшения беседы - текст появился» (the owner,
  // 2026-11-27): the first read went to a helper whose place was taken.
  testWidgets('a read that failed is read again with the next snapshot, '
      'one that did not is not', (tester) async {
    tester.view
      ..physicalSize = const Size(600, 300)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var reads = 0;
    Future<void> showOf(AgentSession of) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ru'),
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Material(
            child: ConversationView(
              session: of,
              read: (_) async => ++reads == 1 ? null : entries,
              links: links,
              onPlace: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
    }

    AgentSession snapshot() => AgentSession.fromJson({
      ...agentSessionJson(state: 'idleInferred'),
      'conversation': {'key': 'claude:abc', 'length': 60},
    });
    final first = snapshot();
    await showOf(first);
    expect(reads, 1);
    expect(find.byType(MdGridView), findsNothing);
    // The same widget again, with no snapshot: not read again.
    await showOf(first);
    expect(reads, 1);
    // The next snapshot, the same conversation said.
    await showOf(snapshot());
    expect(reads, 2);
    expect(
      mdGridDrawn(tester, find.byType(MdGridView)).join('\n'),
      contains('ответ 59'),
    );
    await showOf(snapshot());
    expect(reads, 2, reason: 'read, it waits for the conversation to move');
  });

  testWidgets('scrolled up, the page says where, and a press takes it down', (
    tester,
  ) async {
    final places = <int?>[];
    await show(tester, onPlace: places.add);
    final position = scrolled(tester);
    expect(position.pixels, textEnd(tester));
    expect(jump, findsNothing);

    position.jumpTo(0);
    await tester.pump();
    expect(places.last, 0);
    expect(jump, findsOneWidget);
    // «кнопке "Перейти вниз" добавь тень» (the owner, 2026-11-13).
    final ground = tester.widget<DecoratedBox>(
      find.ancestor(of: jump, matching: find.byType(DecoratedBox)).first,
    );
    expect((ground.decoration as BoxDecoration).boxShadow, isNotEmpty);

    await tester.tap(jump);
    await tester.pump();
    await tester.pump();
    expect(position.pixels, textEnd(tester));
    expect(places.last, isNull, reason: 'at the end there is no place');
    expect(jump, findsNothing);
  });

  // «не показывать кнопку "Перейти вниз" на последних пустых строках»
  // (the owner's task 87).
  testWidgets("with only the room under the agent's state out of sight, no "
      'button down, and the place is kept', (tester) async {
    final places = <int?>[];
    await show(tester, onPlace: places.add);
    final view = find.byType(MdGridView);
    final room = tester.widget<MdGridView>(view).endRoom;
    final line = mdGridUnder(tester, view).cellSize.height;
    final position = scrolled(tester);
    expect(room, greaterThan(0));

    position.jumpTo(textEnd(tester) - room * line);
    await tester.pump();
    expect(jump, findsNothing);
    expect(places.last, isNotNull, reason: 'off the end, it is a place');

    position.jumpTo(textEnd(tester) - (room + 1) * line);
    await tester.pump();
    expect(jump, findsOneWidget);
  });

  // The owner's word of 2026-11-12: «не верх, а низ является началом для
  // текста».
  testWidgets('the page is held by its bottom', (tester) async {
    await show(tester);
    expect(tester.widget<MdGridView>(find.byType(MdGridView)).endHolds, isTrue);
  });

  // TODO.md, the owner's, 2026-11-13: «пока история небольшая, пусть она
  // прижимается к низу, а не к верху».
  testWidgets('a short page rests on the bottom', (tester) async {
    await show(tester, said: entries.take(2).toList());
    final short = tester.getRect(find.byType(MdGridView));
    final grid = mdGridUnder(tester, find.byType(MdGridView));
    expect(short.bottom, placeOf(tester), reason: 'on the bottom');
    expect(
      short.height,
      (grid.mdLayout!.lineCount + 7) * grid.cellSize.height,
      reason: 'as tall as its lines, the state and the room under it',
    );
    expect(short.top, greaterThan(0));
    expect(jump, findsNothing);
  });

  testWidgets('a short page grown past its place goes on at its end', (
    tester,
  ) async {
    AgentSession sized(int length) => AgentSession.fromJson({
      ...agentSessionJson(state: 'idleInferred'),
      'conversation': {'key': 'claude:abc', 'length': length},
    });
    await show(tester, said: entries.take(2).toList(), of: sized(2));
    await show(tester, of: sized(60));
    expect(
      tester.getRect(find.byType(MdGridView)),
      // The map and its line beside it, a point of its own.
      Rect.fromLTWH(0, 0, 600 - map(tester) - 1, placeOf(tester)),
    );
    final position = scrolled(tester);
    expect(position.maxScrollExtent, greaterThan(0));
    expect(position.pixels, textEnd(tester));
    expect(jump, findsNothing);
  });

  // «внизу истории всегда должна быть пустая строка», «скролл истории
  // сделай до границ содержимого - т.е. не поднимай историю выше нижней
  // границы» (the owner, 2026-11-26): a blank line under the text, the
  // agent's state, five blank lines under it, «вместо 7 строк сделай 5
  // строк» (2026-11-27), and the scroll ends there.
  testWidgets('a long page ends five lines under its state, and scrolls '
      'no further', (tester) async {
    await show(tester);
    final position = scrolled(tester);
    final grid = mdGridUnder(tester, find.byType(MdGridView));
    expect(position.pixels, textEnd(tester));
    expect(position.maxScrollExtent, textEnd(tester));
    expect(
      textEnd(tester),
      (grid.mdLayout!.lineCount + 7) * grid.cellSize.height - grid.size.height,
      reason: 'a blank line, the state and five blank lines under the text',
    );
    expect(
      mdGridDrawn(tester, find.byType(MdGridView)).last,
      contains('ответ 59'),
    );
    expect(jump, findsNothing);
  });

  // «кнопка "перейти вниз" переходит в самый низ. но надо сделать так,
  // чтобы при узком окне состояние и строка над ним не уходили за верхнюю
  // границу» (the owner, 2026-11-27).
  testWidgets('a page lower than the lines under its text goes down with the '
      'button only till the line over the state stands at its top', (
    tester,
  ) async {
    final agentState = find.byKey(const ValueKey('conversation-agent-state'));
    await show(tester, height: 100);
    final position = scrolled(tester);
    final grid = mdGridUnder(tester, find.byType(MdGridView));
    final line = grid.cellSize.height;
    final lines = grid.mdLayout!.lineCount;
    final page = tester.getRect(find.byType(MdGridView));
    expect(page.height, lessThan(7 * line));
    expect(position.pixels, lines * line, reason: 'opened at its end');
    expect(position.maxScrollExtent, lines * line, reason: 'and no further');
    expect(tester.getRect(agentState).top, closeTo(page.top + line, 0.5));

    position.jumpTo(0);
    await tester.pump();
    await tester.tap(jump);
    await tester.pump();
    await tester.pump();
    expect(position.pixels, lines * line);
    expect(tester.getRect(agentState).top, closeTo(page.top + line, 0.5));
    expect(jump, findsNothing);
  });

  // «полосу прокрутки из беседы можно убрать. её заменяет окно на карте»
  // (the owner, 2026-11-27).
  testWidgets('the page has no scrollbar: the map shows where it stands', (
    tester,
  ) async {
    await show(tester);
    expect(scrolled(tester).maxScrollExtent, greaterThan(0));
    expect(find.byWidgetPredicate((w) => w is RawScrollbar), findsNothing);
    expect(mapKey, findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('a short page does not scroll past its end', (tester) async {
    await show(tester, said: entries.take(2).toList());
    expect(scrolled(tester).maxScrollExtent, 0);
  });

  // «добавь в историю текущее состояние агента», «состояние строкой в конце
  // истории, как в панели», «состояние пусть будет прям в истории. но
  // добавь пустую строку перед ним» (the owner, 2026-11-26); taken away
  // that day, «убери состояние и истории», and back: «верни состояние
  // агента в беседу» (2026-11-27).
  testWidgets('the agent\'s state stands in the page a blank line under its '
      'text and over its end, its row\'s sign before its words, and follows '
      'the session', (tester) async {
    final words = lookupAppLocalizations(const Locale('ru'));
    final agentState = find.byKey(const ValueKey('conversation-agent-state'));
    await show(tester);
    expect(
      find.descendant(
        of: agentState,
        matching: find.text(words.agentStateIdle),
      ),
      findsOne,
    );
    expect(
      find.descendant(of: agentState, matching: find.byType(FittedBox)),
      findsOne,
      reason: 'the sign of its row on the panel',
    );
    // At the page's end: its text, a blank line, the state, five blank
    // lines on the bottom.
    final grid = mdGridUnder(tester, find.byType(MdGridView));
    final line = grid.cellSize.height;
    final page = tester.getRect(find.byType(MdGridView));
    expect(
      tester.getRect(agentState).top,
      closeTo(page.bottom - 6 * line, 0.5),
    );
    expect(tester.getRect(agentState).height, closeTo(line, 0.5));
    // Two characters in, the sign in the marks' column after them, the
    // words two more on: «сделай у состояние отступ в два символа» (the
    // owner, 2026-11-26).
    final state = find.descendant(
      of: agentState,
      matching: find.text(words.agentStateIdle),
    );
    expect(
      tester.getRect(state).left - page.left,
      closeTo(4 * grid.cellSize.width, 0.5),
    );
    // Each letter in its cell: «в состоянии буквы должны быть в своих
    // ячейках. сейчас строка шире, чем должна быть» (the owner,
    // 2026-11-27).
    expect(
      tester.getSize(state).width,
      closeTo(words.agentStateIdle.length * grid.cellSize.width, 0.5),
    );
    // Up the page, it goes down with the text.
    final position = scrolled(tester);
    position.jumpTo(position.pixels - 7 * line);
    await tester.pump();
    expect(tester.getRect(agentState).top, closeTo(page.bottom + line, 0.5));

    final working = AgentSession.fromJson({
      ...agentSessionJson(state: 'working'),
      'conversation': {'key': 'claude:abc', 'length': 60},
    });
    await show(tester, of: working);
    expect(
      find.descendant(
        of: agentState,
        matching: find.text(words.agentStateWorking),
      ),
      findsOne,
    );
  });

  // «можем Ждёт из карточки перенести и в Беседу? рядом с состоянием?» (the
  // owner's task 636, 2026-12-30).
  group('what the session waits for', () {
    final ru = lookupAppLocalizations(const Locale('ru'));
    final agentState = find.byKey(const ValueKey('conversation-agent-state'));
    final said = find.descendant(
      of: agentState,
      matching: find.byType(RichText),
    );
    const long =
        'полная проверка main, минут сорок: её ждут ещё три ветки, и моя '
        'среди них последняя, а за ней вливание, показ и отчёт о том, что '
        'упало у соседей и почему';

    AgentSession waiting(
      Map<String, Object?>? wait, {
      String state = 'waitingInput',
      String? turnFailure,
    }) => AgentSession.fromJson({
      ...agentSessionJson(state: state, turnFailure: turnFailure),
      'conversation': {'key': 'claude:abc', 'length': 60},
      'waiting': ?switch (wait) {
        final wait? => {'since': '2026-12-30T10:00:00.000Z', ...wait},
        null => null,
      },
    });

    /// The words at the page's end, without what keeps a command whole.
    String words(WidgetTester tester) =>
        withoutJoiners(tester.widget<RichText>(said).text.toPlainText());

    Color? colourOf(WidgetTester tester, String words) {
      Color? found;
      TextStyle style = const TextStyle();
      void visit(InlineSpan span, TextStyle over) {
        if (span is! TextSpan) return;
        final own = over.merge(span.style);
        if (span.text?.contains(words) ?? false) found = own.color;
        for (final child in span.children ?? const <InlineSpan>[]) {
          visit(child, own);
        }
      }

      visit(tester.widget<RichText>(said).text, style);
      return found;
    }

    int linesOf(WidgetTester tester) {
      final cell = mdGridUnder(tester, find.byType(MdGridView)).cellSize;
      return (tester.getSize(said).height / cell.height).round();
    }

    testWidgets('stands after the state, quiet, with its limit', (
      tester,
    ) async {
      await withClock(Clock.fixed(DateTime.utc(2026, 12, 30, 12)), () async {
        await show(
          tester,
          of: waiting({
            'for': 'own',
            'what': 'проверка main',
            'until': '2026-12-30T14:20:00.000Z',
          }),
          width: 900,
        );
        final until = formatClockTime(ru, DateTime.utc(2026, 12, 30, 14, 20));
        expect(
          words(tester),
          'ждёт своё · проверка main. Если затянется, позову в $until.',
        );
        expect(linesOf(tester), 1);
        final own = waiting({'for': 'own', 'what': 'x'});
        expect(
          colourOf(tester, 'ждёт своё'),
          agentStateColour(agentSessionShownState(own), Brightness.light),
        );
        expect(
          colourOf(tester, 'проверка main'),
          consoleTheme(Brightness.light).foreground.withValues(alpha: 0.6),
        );

        // A limit of another day, ahead and then past: the day as well, as
        // the card.
        await show(
          tester,
          of: waiting({
            'for': 'own',
            'what': 'проверка main',
            'until': '2027-01-01T14:20:00.000Z',
          }),
          width: 900,
        );
        final ahead = formatDayAndTime(ru, DateTime.utc(2027, 1, 1, 14, 20));
        expect(
          words(tester),
          'ждёт своё · проверка main. Если затянется, позову $ahead.',
        );

        await show(
          tester,
          of: waiting({
            'for': 'own',
            'what': 'проверка main',
            'until': '2026-12-28T14:20:00.000Z',
            'overdue': true,
          }),
          width: 900,
        );
        final day = formatDayAndTime(ru, DateTime.utc(2026, 12, 28, 14, 20));
        expect(words(tester), 'ждёт своё · проверка main. Срок вышел $day.');
      });
    });

    testWidgets('is said of the owner too, after the failure of the turn, '
        'and only when the session says it', (tester) async {
      await show(tester, of: waiting({'for': 'owner', 'what': 'твоё слово'}));
      expect(words(tester), '${ru.agentStateWaitingInput} · твоё слово');

      final failed = waiting({
        'for': 'owner',
        'what': 'твоё слово',
      }, turnFailure: 'rate_limit');
      await show(tester, of: failed);
      expect(
        words(tester),
        '${agentSessionStateLabel(ru, failed)} · твоё слово',
      );
      expect(words(tester).split(' · '), hasLength(3));

      // At work again, the word carried and nothing said: the state alone.
      for (final wait in [
        null,
        {'for': 'own', 'carried': true},
      ]) {
        await show(tester, of: waiting(wait, state: 'working'));
        expect(words(tester), ru.agentStateWorking);
      }
    });

    testWidgets('goes on under the state, whole, over the room at the end', (
      tester,
    ) async {
      await show(tester, of: waiting({'for': 'own', 'what': long}));
      final grid = mdGridUnder(tester, find.byType(MdGridView));
      final cell = grid.cellSize;
      final page = tester.getRect(find.byType(MdGridView));
      final lines = linesOf(tester);
      expect(lines, greaterThan(2));
      expect(words(tester), 'ждёт своё · $long');
      final paragraph = tester.renderObject<RenderParagraph>(said);
      expect(paragraph.didExceedMaxLines, isFalse);
      // In the page's lines and columns, five blank lines under it.
      final at = tester.getRect(said);
      expect(at.top, closeTo(page.bottom - (5 + lines) * cell.height, 0.5));
      expect(at.bottom, closeTo(page.bottom - 5 * cell.height, 0.5));
      expect(at.left - page.left, closeTo(4 * cell.width, 0.5));
      expect(at.right, lessThanOrEqualTo(page.right + 0.5));
      expect(tester.getRect(agentState).height, closeTo(at.height, 0.5));
    });

    testWidgets('come, grown or gone, it leaves a page at its end there, and '
        'one scrolled up where it is', (tester) async {
      final alone = waiting(null);
      final short = waiting({'for': 'own', 'what': 'проверка'});
      final tall = waiting({'for': 'own', 'what': long});
      await show(tester, of: alone);
      final position = scrolled(tester);
      var end = position.maxScrollExtent;
      for (final (of, moves) in [
        (tall, greaterThan(end)),
        (short, equals(end)),
        (tall, greaterThan(end)),
        (alone, equals(end)),
      ]) {
        await show(tester, of: of);
        await tester.pump();
        expect(position.maxScrollExtent, moves);
        expect(position.pixels, position.maxScrollExtent);
        expect(jump, findsNothing);
      }

      end = position.maxScrollExtent;
      final up = end - 200;
      position.jumpTo(up);
      await tester.pump();
      for (final of in [tall, short, alone]) {
        await show(tester, of: of);
        await tester.pump();
        expect(position.pixels, up);
      }
    });

    testWidgets('is read to its last line on a page lower than it', (
      tester,
    ) async {
      final tall = waiting({'for': 'own', 'what': long});
      await show(tester, of: tall, height: 60, width: 300);
      final cell = mdGridUnder(tester, find.byType(MdGridView)).cellSize;
      final page = tester.getRect(find.byType(MdGridView));
      expect(linesOf(tester) * cell.height, greaterThan(page.height));
      final position = scrolled(tester);
      expect(position.pixels, position.maxScrollExtent);
      expect(tester.getRect(said).bottom, closeTo(page.bottom, 0.5));
      expect(jump, findsNothing);
    });

    // The review of task 636: on a low page its end went under the bottom.
    // On one of any height the page stood a few points over its end, and
    // the next answer came under the bottom.
    for (final height in [300.0, 60.0]) {
      for (final (name, wide) in [('numbers', 600.0), ('width', 700.0)]) {
        testWidgets('a page $height high at its end is there with other '
            '$name, and goes on with the next answer', (tester) async {
          final tasks = _Tasks({});
          final wait = {'for': 'own', 'what': long};
          await show(
            tester,
            of: waiting(wait),
            trackerTasks: tasks,
            height: height,
          );
          final position = scrolled(tester);
          expect(position.pixels, position.maxScrollExtent);

          if (name == 'numbers') {
            tasks.retitle(80, 'Задача');
            await tester.pump();
          } else {
            await show(
              tester,
              of: waiting(wait),
              trackerTasks: tasks,
              height: height,
              width: wide,
            );
          }
          await tester.pump();
          await tester.pump();
          final end = position.maxScrollExtent;
          expect(position.pixels, end);
          expect(jump, findsNothing);

          await show(
            tester,
            said: [
              ...entries,
              ConversationEntry(
                kind: ConversationEntryKind.answer,
                text: 'ещё ответ',
                at: DateTime.utc(2026, 11, 12, 11),
              ),
            ],
            of: AgentSession.fromJson({
              ...agentSessionJson(state: 'waitingInput'),
              'conversation': {'key': 'claude:abc', 'length': 61},
              'waiting': {'since': '2026-12-30T10:00:00.000Z', ...wait},
            }),
            trackerTasks: tasks,
            height: height,
            width: wide,
          );
          await tester.pump();
          expect(position.maxScrollExtent, greaterThan(end));
          expect(position.pixels, position.maxScrollExtent);
        });
      }
    }

    // The second review of task 636: with the find bar closed the page stood
    // the bar's height over its end where the words fit and the blank lines
    // under them do not, and the words grown went under the bottom.
    for (final height in [100.0, 140.0, 180.0, 300.0]) {
      testWidgets('a page $height high at its end is there with the find bar '
          'come and gone', (tester) async {
        await show(
          tester,
          of: waiting({'for': 'own', 'what': long}),
          height: height,
        );
        final position = scrolled(tester);
        final end = position.maxScrollExtent;
        expect(position.pixels, end);
        final grid = tester.state<MdGridViewState>(find.byType(MdGridView));
        grid.openFind();
        await tester.pump();
        await tester.pump();
        expect(find.byKey(const ValueKey('markdown-find')), findsOne);
        expect(position.pixels, position.maxScrollExtent);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump();
        expect(find.byKey(const ValueKey('markdown-find')), findsNothing);
        expect(position.maxScrollExtent, end);
        expect(position.pixels, end);

        await show(
          tester,
          of: waiting({'for': 'own', 'what': '$long $long'}),
          height: height,
        );
        await tester.pump();
        expect(position.maxScrollExtent, greaterThan(end));
        expect(position.pixels, position.maxScrollExtent);
      });
    }

    testWidgets('is cut at the find bar on a page lower than it', (
      tester,
    ) async {
      await show(tester, of: waiting({'for': 'own', 'what': long}), height: 80);
      final position = scrolled(tester);
      tester.state<MdGridViewState>(find.byType(MdGridView)).openFind();
      await tester.pump();
      await tester.pump();
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
      final bar = tester.getRect(find.byKey(const ValueKey('markdown-find')));
      expect(tester.getRect(said).top, lessThan(bar.bottom));

      // What is left of the words by every clip over them.
      var seen = tester.getRect(said);
      var child = tester.renderObject(said);
      for (var over = child.parent; over != null; over = over.parent) {
        final clip = over.describeApproximatePaintClip(child);
        if (clip != null) {
          final onPage = MatrixUtils.transformRect(
            over.getTransformTo(null),
            clip,
          );
          seen = seen.intersect(onPage);
        }
        child = over;
      }
      expect(seen.top, greaterThanOrEqualTo(bar.bottom - 0.5));
      expect(seen.bottom, greaterThan(bar.bottom));
    });
  });

  // Seen as the window started, on the trial of task 636: the tracker's list
  // came after the conversation, `#80` became a link, the same lines were
  // drawn anew, and the state was gone till the session's next change.
  testWidgets('the agent\'s state stays as the numbers on the page become '
      'links', (tester) async {
    final agentState = find.byKey(const ValueKey('conversation-agent-state'));
    final tasks = _Tasks({});
    await show(
      tester,
      said: [
        ConversationEntry(
          kind: ConversationEntryKind.answer,
          text: 'сделано #80',
          at: DateTime.utc(2026, 11, 12, 10),
        ),
      ],
      of: ofTasks,
      trackerTasks: tasks,
    );
    final before = tester.getRect(agentState);
    tasks.retitle(80, 'Задача');
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(agentState, findsOne);
    expect(tester.getRect(agentState), before);
  });

  // «состояние наложилось на подсказки» (the owner, 2026-11-30, task 31):
  // on the picture, the word found lit in the ways, the find bar open over
  // the page, and the state over the last of them, as high as the bar is.
  for (final (name, count) in [('long', 60), ('short', 2)]) {
    testWidgets('on a $name page with the find bar open the state stands a '
        'blank line under the text, not the bar\'s height over it', (
      tester,
    ) async {
      final agentState = find.byKey(const ValueKey('conversation-agent-state'));
      await show(tester, said: entries.take(count).toList());
      tester.state<MdGridViewState>(find.byType(MdGridView)).openFind();
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('markdown-find')), findsOne);
      final grid = mdGridUnder(tester, find.byType(MdGridView));
      final line = grid.cellSize.height;
      final view = tester.getRect(find.byKey(const ValueKey('markdown-grid')));
      final pixels = tester
          .state<ScrollableState>(
            find.descendant(
              of: find.byKey(const ValueKey('markdown-grid')),
              matching: find.byType(Scrollable),
            ),
          )
          .position
          .pixels;
      final textBottom = view.top + grid.mdLayout!.lineCount * line - pixels;
      expect(tester.getRect(agentState).top, closeTo(textBottom + line, 0.5));
    });
  }

  testWidgets('a long page fills its place', (tester) async {
    await show(tester);
    expect(
      tester.getRect(find.byType(MdGridView)),
      // The map and its line beside it, a point of its own.
      Rect.fromLTWH(0, 0, 600 - map(tester) - 1, placeOf(tester)),
    );
  });

  testWidgets('a page left scrolled up opens there, with its button', (
    tester,
  ) async {
    await show(tester, place: 0);
    final position = scrolled(tester);
    expect(position.pixels, 0);
    expect(jump, findsOneWidget);
  });

  // TODO.md, the owner's, 2026-11-15: «у истории сделать mini-map справа.
  // задача: быстро переходить по промптам и сводкам из set_summary».
  // The owner's messages alone go into the header over the page and the
  // summary the helper keeps: a line the window typed into the console,
  // `Saqlume: …`, bare or as a tracker's event, and a command the owner
  // ran, `!pwd`, are none (the helper's `isWindowsLine` and
  // `takeOwnerCommands`).
  test("the window's lines and the commands are not the owner's words", () {
    ConversationEntry entry(ConversationEntryKind kind, String text) =>
        ConversationEntry(kind: kind, text: text, at: DateTime.utc(2026));
    final said = [
      entry(ConversationEntryKind.prompt, 'первый'),
      entry(ConversationEntryKind.answer, 'ответ один'),
      entry(ConversationEntryKind.prompt, 'я недавно переименовывал P1'),
      entry(ConversationEntryKind.answer, 'ответ два'),
      entry(
        ConversationEntryKind.prompt,
        '$trackerToldMarkВладелец решил находку 20 задачи',
      ),
      entry(ConversationEntryKind.answer, 'ответ три'),
      entry(
        ConversationEntryKind.prompt,
        '  [event 12-3] Saqlume: этап «Проба» принят',
      ),
      entry(ConversationEntryKind.answer, 'ответ четыре'),
      entry(ConversationEntryKind.prompt, '!pwd'),
    ];
    expect(
      [for (final entry in said) entry.notInTheHeader],
      [false, false, false, false, true, false, true, false, true],
    );

    // The helper trims the line whole: the mark with nothing after it is
    // the owner's.
    expect(
      entry(ConversationEntryKind.prompt, 'Saqlume: ').notInTheHeader,
      isFalse,
    );
    expect(
      entry(
        ConversationEntryKind.prompt,
        '[event 3-1] Saqlume: ',
      ).notInTheHeader,
      isFalse,
    );
  });

  // «давай показывать весь текст хода» (the owner's task 340): the helper's
  // new kinds are read in their places.
  test("the kinds of a turn's texts are read in their places", () {
    expect(
      conversationEntriesInPlace({
        'entries': [
          for (final kind in ['interim', 'aside', 'later'])
            {'kind': kind, 'text': kind, 'at': '2026-12-14T13:00:00Z'},
        ],
      }).map((entry) => entry?.kind),
      [ConversationEntryKind.interim, ConversationEntryKind.aside, null],
    );
    expect(HistoryFilter.prompts.shows(ConversationEntryKind.aside), isFalse);
    expect(HistoryFilter.tasks.shows(ConversationEntryKind.interim), isFalse);
  });

  group('the map', () {
    final talk = [
      for (var i = 0; i < 20; i++) ...[
        ConversationEntry(
          kind: ConversationEntryKind.prompt,
          text: 'вопрос $i\nвторая строка',
          at: DateTime.utc(2026, 11, 12, 10, i),
        ),
        ConversationEntry(
          kind: i.isEven
              ? ConversationEntryKind.answer
              : ConversationEntryKind.now,
          text: 'ответ $i',
          at: DateTime.utc(2026, 11, 12, 10, i),
        ),
      ],
    ];
    final page = conversationPage(talk, time: (_) => '10:00');

    /// Where the page stands on the map: two lines of the page a point of it,
    /// as History 2's map, «в истории 2 видимая часть карты ограничена.
    /// давай сделаем также в истории» (the owner, 2026-11-26).
    MdMapFrame frameOf(WidgetTester tester) {
      final grid = tester.state<MdGridViewState>(find.byType(MdGridView));
      final place = grid.map(const [])!;
      return MdMapFrame(
        whole: place.whole,
        view: place.view,
        top: place.top,
        height: tester.getSize(mapKey).height,
        // Two lines of the page a point: «сожми карту вдвое» (the owner,
        // 2026-11-26).
        scale:
            1 /
            (2 * mdGridUnder(tester, find.byType(MdGridView)).cellSize.height),
      );
    }

    /// Where the entry at [source] in the page stands on the map.
    double onMap(WidgetTester tester, int source) {
      final grid = tester.state<MdGridViewState>(find.byType(MdGridView));
      return frameOf(tester).mapY(grid.map([source])!.at.single!);
    }

    /// Where entry [index] of [talk] stands on the map, from its top.
    double strokeOf(WidgetTester tester, int index) =>
        onMap(tester, page.frames[index].start);

    // «при нажатии на minimap точка пусть становится центром окна, а не
    // верхом» (the owner, 2026-11-15), on a stroke too: «не выравнивай окно
    // на карте» (the owner, 2026-11-26), where a press on a step's stroke
    // took it to the top.
    testWidgets('a press on a stroke takes the place pressed to the middle '
        'of the part in sight', (tester) async {
      await show(tester, said: talk);
      expect(tester.getSize(mapKey), Size(map(tester), placeOf(tester)));
      // The strokes, then the part in sight.
      expect(
        find.descendant(of: mapKey, matching: find.byType(CustomPaint)),
        paints
          ..rect()
          ..rect()
          ..rect(),
      );
      final position = scrolled(tester);
      expect(position.pixels, textEnd(tester));

      // The sixth step: entry 23.
      final y = strokeOf(tester, 23) + 1;
      final frame = frameOf(tester);
      final middle = frame.inPage(y) - frame.view / 2;
      expect(middle, inExclusiveRange(0, position.maxScrollExtent));
      await tester.tapAt(tester.getTopLeft(mapKey) + Offset(5, y));
      await tester.pump();
      // On a whole line: «выравнивай окно так, чтобы при открытии не было
      // половинок строк» (the owner, 2026-11-26).
      final cell = mdGridUnder(tester, find.byType(MdGridView)).cellSize;
      expect(
        position.pixels,
        moreOrLessEquals((middle / cell.height).round() * cell.height),
      );
      expect((position.pixels - middle).abs(), lessThanOrEqualTo(cell.height));
      expect(
        position.pixels / cell.height,
        moreOrLessEquals((position.pixels / cell.height).roundToDouble()),
        reason: 'no line cut on the top',
      );
      expect(jump, findsOneWidget);
    });

    // The backlog's «мини-карта Истории при открытой полосе» (2026-11-19):
    // the find bar over the page, the map beside both. The map draws the
    // page at its own scale, so the bar only makes the part in sight
    // shorter.
    testWidgets('with the find bar open a press on a stroke takes the place '
        'pressed to the middle of the words in sight', (tester) async {
      await show(tester, said: talk);
      tester.state<MdGridViewState>(find.byType(MdGridView)).openFind();
      await tester.pump();
      await tester.pump();
      expect(find.byType(MdFindBar), findsOne);
      final grid = tester.state<MdGridViewState>(find.byType(MdGridView));
      final view = grid.map(const [])!.view;
      final bar = tester.getSize(find.byType(MdFindBar)).height;
      expect(bar, MdFindBar.height);
      // The words in sight: the page's height less the bar.
      expect(
        view,
        moreOrLessEquals(tester.getSize(find.byType(MdGridView)).height - bar),
      );
      final y = strokeOf(tester, 23) + 0.5;
      await tester.tapAt(tester.getTopLeft(mapKey) + Offset(5, y));
      await tester.pump();
      final cell = mdGridUnder(tester, find.byType(MdGridView)).cellSize;
      final line = grid.linesBetween(page.frames[23].start, null)!.top;
      // Its line in the middle of the words under the bar, a line off at
      // the most: the window's top goes to a whole line.
      expect((line - (bar + view / 2)).abs(), lessThanOrEqualTo(cell.height));
      // And on the map, where it was pressed: in the window's middle.
      final frame = frameOf(tester);
      expect(
        (strokeOf(tester, 23) - (frame.windowTop + frame.windowHeight / 2))
            .abs(),
        lessThanOrEqualTo(1),
      );
    });

    // «при нажатии ничего не подчеркивай цветом в истории» (the owner,
    // 2026-11-26), where the entry a stroke took to the top lit and faded.
    testWidgets('a press on a stroke lights nothing on the page', (
      tester,
    ) async {
      await show(tester, said: talk);
      final render = mdGridUnder(tester, find.byType(MdGridView));
      final position = scrolled(tester);
      final layout = render.mdLayout!;
      final y = strokeOf(tester, 23);
      await tester.tapAt(tester.getTopLeft(mapKey) + Offset(5, y + 1));
      await tester.pump();
      expect(position.pixels, lessThan(textEnd(tester)), reason: 'moved');
      for (var i = 0; i < layout.lineCount; i++) {
        expect(render.flashOf(layout.line(i)), 0, reason: 'line $i');
      }
    });

    /// Whether [colour] is the window's over the part in sight: a ground
    /// alone, «убери рамку окна, оставь только фон» (the owner,
    /// 2026-11-26).
    bool isWindow(Color colour) =>
        colour.toARGB32() & 0xFFFFFF == mdMapWindow.toARGB32() & 0xFFFFFF;

    /// An answer's band on the map as it was: the page's words, faint, on
    /// the map's ground.
    Color answerBand(WidgetTester tester) {
      final theme = Theme.of(tester.element(mapKey));
      return Color.alphaBlend(
        consoleTheme(theme.brightness).foreground.withValues(alpha: 0.12),
        theme.colorScheme.surfaceDim,
      );
    }

    /// The map's strokes as its painter draws them, its frame, its ground
    /// and the line beside it, drawn on its own, apart.
    ({
      List<Rect> strokes,
      Paint? frame,
      Paint? window,
      Paint? ground,
      Paint? rule,
    })
    drawn(WidgetTester tester) {
      final painter = find.descendant(
        of: mapKey,
        matching: find.byType(CustomPaint),
      );
      final strokes = <Rect>[];
      Paint? frame;
      Paint? window;
      Paint? ground;
      final whole = Offset.zero & tester.getSize(mapKey);
      Paint? rule;
      expect(
        find.byKey(const ValueKey('conversation-map-rule')),
        paints..everything((method, arguments) {
          if (method == #drawRect) rule = arguments[1] as Paint;
          return true;
        }),
      );
      expect(
        painter,
        paints..everything((method, arguments) {
          if (method == #drawRect) {
            final paint = arguments[1] as Paint;
            if (paint.style == PaintingStyle.stroke) {
              frame = paint;
            } else if (isWindow(paint.color)) {
              window = paint;
            } else if (arguments[0] == whole) {
              ground = paint;
            } else {
              strokes.add(arguments[0] as Rect);
            }
          }
          return true;
        }),
      );
      return (
        strokes: strokes,
        frame: frame,
        window: window,
        ground: ground,
        rule: rule,
      );
    }

    /// The windows the map draws: one, over the part in sight or where
    /// a press under the pointer takes it.
    List<Rect> sightsOf(WidgetTester tester, {bool outlined = false}) {
      final sights = <Rect>[];
      expect(
        find.descendant(of: mapKey, matching: find.byType(CustomPaint)),
        paints..everything((method, arguments) {
          final paint = arguments.length > 1 ? arguments[1] : null;
          if (method == #drawRect &&
              paint is Paint &&
              isWindow(paint.color) &&
              (paint.style == PaintingStyle.stroke) == outlined) {
            sights.add(arguments[0] as Rect);
          }
          return true;
        }),
      );
      return sights;
    }

    /// Where the map draws the stroke of [said]'s entry [index].
    double at(WidgetTester tester, List<ConversationEntry> said, int index) =>
        onMap(
          tester,
          conversationPage(said, time: (_) => '10:00').frames[index].start,
        );

    /// How many lines of the page [said]'s entry [index] takes.
    double linesOf(
      WidgetTester tester,
      List<ConversationEntry> said,
      int index,
    ) {
      final frames = conversationPage(said, time: (_) => '10:00').frames;
      final grid = tester.state<MdGridViewState>(find.byType(MdGridView));
      final place = grid.map(
        [frames[index].start],
        ends: [
          if (index + 1 < frames.length) frames[index + 1].start else null,
        ],
      )!;
      final line = mdGridUnder(tester, find.byType(MdGridView)).cellSize.height;
      return (place.till.single - place.at.single!) / line;
    }

    /// How high the map draws the stroke of [said]'s entry [index]: a point
    /// for its first line and half a point, two lines of the page a point,
    /// for each line after it.
    double highOf(
      WidgetTester tester,
      List<ConversationEntry> said,
      int index,
    ) => 1 + (linesOf(tester, said, index) - 1) / 2;

    /// The lines of the page above the end counted, a little at a time.
    Future<void> countAll(WidgetTester tester) async {
      bool complete() =>
          mdGridUnder(tester, find.byType(MdGridView)).mdLayout!.complete;
      for (var i = 0; i < 2000 && !complete(); i++) {
        await tester.pump(Duration.zero);
      }
      expect(complete(), isTrue);
    }

    /// Slides the page under the map till [said]'s entry [index] stands at
    /// [y] on it, the page counted whole.
    Future<void> slide(
      WidgetTester tester,
      List<ConversationEntry> said,
      int index,
      double y,
    ) async {
      final frame = frameOf(tester);
      final run = frame.whole - frame.view;
      final over = frame.whole * frame.scale - frame.height;
      expect(over, greaterThan(0), reason: 'the page runs past the map');
      final inPage = frame.inPage(at(tester, said, index));
      scrolled(tester).jumpTo((inPage * frame.scale - y) / over * run);
      await tester.pump();
      expect(at(tester, said, index), moreOrLessEquals(y));
    }

    /// The task and its step, then [talk].
    List<ConversationEntry> tasked(List<ConversationEntry> talk) => [
      ConversationEntry(
        kind: ConversationEntryKind.task,
        text: 'задача',
        at: DateTime.utc(2026, 11, 12, 10),
      ),
      ConversationEntry(
        kind: ConversationEntryKind.now,
        text: 'первый шаг',
        at: DateTime.utc(2026, 11, 12, 10),
      ),
      ...talk,
    ];

    // «окно выделяй цветом блока истории без заливки. пункты тонкой
    // линией», «линию Сейчас под Задача убирай только к том случае, если
    // она в miniMap сливается с Задачей» (the owner, 2026-11-15), then
    // «добавим туда линии промптов (прижаты вправо, размер у всех линий
    // одинаковый). линии "Сейчас" прижми влево, но с отступом» (the owner,
    // 2026-11-26).
    testWidgets('the task a thin line across, a step on the left, a prompt '
        'on the right, all one length, the part in sight under History 2\'s '
        'window', (tester) async {
      final said = tasked(talk);
      const edge = Color(0xFFA65A24);
      await show(tester, said: said, edge: edge);
      final width = map(tester);
      final (:strokes, :frame, :window, :ground, :rule) = drawn(tester);
      final stroke = (width - 1) / 2;
      // Two lines of the page a point of the map: the step a line under
      // its task runs into it, and is left out.
      expect(at(tester, said, 1) - at(tester, said, 0), 0.5);
      expect(strokes, [
        Rect.fromLTWH(0, at(tester, said, 0), width, 1),
        for (var i = 2; i < said.length; i++)
          if (said[i].kind == ConversationEntryKind.prompt)
            Rect.fromLTWH(
              width - stroke,
              at(tester, said, i),
              stroke,
              highOf(tester, said, i),
            )
          else if (said[i].kind == ConversationEntryKind.now)
            Rect.fromLTWH(0, at(tester, said, i), stroke, 1),
      ]);
      expect(strokes, hasLength(1 + 20 + 10), reason: 'no answer marked');
      // The part in sight under History 2's window, a light grey ground it
      // lets through: «окно в карте сделай как в истории 2», its frame
      // gone: «убери рамку окна, оставь только фон» (the owner,
      // 2026-11-26).
      expect(frame, isNull);
      expect(
        window?.color.toARGB32(),
        mdMapWindow.withValues(alpha: 0.3).toARGB32(),
      );
      // As clear under the pointer: it stands where a press takes it then
      // ([_aimed]), not faint over the part in sight.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getTopLeft(mapKey) + const Offset(5, 1));
      await tester.pump();
      // The window kept, an outline of its ground where a press under the
      // pointer takes it: «текущее окно с карты не убирай. окно под
      // указателем показывай в виде контура без фона. цвета контура - как
      // цвет фона текущего окна» (the owner, 2026-11-26).
      final over = drawn(tester);
      expect(
        over.frame?.color.toARGB32(),
        mdMapWindow.withValues(alpha: 0.3).toARGB32(),
      );
      expect(
        over.window?.color.toARGB32(),
        mdMapWindow.withValues(alpha: 0.3).toARGB32(),
      );
      await mouse.moveTo(Offset.zero);
      await tester.pump();
      // «сделай фон minimap таким же как фон статус бара» (the owner,
      // 2026-11-15).
      final scheme = Theme.of(tester.element(mapKey)).colorScheme;
      expect(ground?.color.toARGB32(), scheme.surfaceDim.toARGB32());
      // «добавь в miniMap границу слева цветом как граница у панелей» (the
      // owner, 2026-11-15): a [VerticalDivider]'s colour in this theme.
      expect(rule?.color.toARGB32(), scheme.outlineVariant.toARGB32());
      // A line of its own beside the map, not over it: «левая сторона окна
      // в minimap перекрашивается серой границей. ... сделай её
      // самостоятельной, вне поля minimap» (the owner's TODO.md,
      // 2026-11-16). The frame and the strokes keep the map's every point.
      final line = tester.getRect(
        find.byKey(const ValueKey('conversation-map-rule')),
      );
      expect(line.width, 1);
      expect(line.right, tester.getTopLeft(mapKey).dx);
      expect(line.height, tester.getSize(mapKey).height);
    });

    /// «на каждом "сейчас" показывай курсор и тултип» (the owner,
    /// 2026-11-16): drawn, the tip and the press to it gone since.
    testWidgets('a second step under its task is drawn', (tester) async {
      final said = [
        ...tasked(const []),
        ConversationEntry(
          kind: ConversationEntryKind.now,
          text: 'второй шаг',
          at: DateTime.utc(2026, 11, 12, 10),
        ),
        ...talk,
      ];
      await show(tester, said: said);
      final width = map(tester);
      final (:strokes, frame: _, window: _, ground: _, rule: _) = drawn(tester);
      // The first step runs into its task, a point apart, and is left out;
      // the second is drawn.
      final step = at(tester, said, 2);
      expect(step - at(tester, said, 0), 1);
      expect(
        strokes,
        contains(Rect.fromLTWH(0, step, (width - 1) / 2, 1)),
        reason: 'drawn',
      );
    });

    testWidgets('a step beside its task, or after a step, is left out where '
        'their lines run together', (tester) async {
      final said = tasked([for (var i = 0; i < 40; i++) ...talk]);
      await show(tester, said: said);
      // The lines above the end counted, a little at a time.
      bool complete() =>
          mdGridUnder(tester, find.byType(MdGridView)).mdLayout!.complete;
      for (var i = 0; i < 2000 && !complete(); i++) {
        await tester.pump(Duration.zero);
      }
      expect(complete(), isTrue);
      // The page's start, on the map's top.
      scrolled(tester).jumpTo(0);
      await tester.pump();
      final task = at(tester, said, 0);
      final step = at(tester, said, 1);
      // A blank line over the first entry, the page's start: «наверху
      // сделай оступ в одну строку» (the owner, 2026-11-29).
      expect(task, lessThan(1));
      expect(step - task, lessThan(2), reason: 'a line under it');
      final (:strokes, frame: _, window: _, ground: _, rule: _) = drawn(tester);
      expect(strokes.first.top, task);
      final steps = strokes
          .where((rect) => rect.left == 0 && rect.width < map(tester))
          .toList();
      expect(steps.where((rect) => rect.top == step), isEmpty);
      // Of the talk's steps one after another, the ones a point and more
      // apart, the last one drawn: «двойные Сейчас показывай также как
      // Задачу и Сейчас - только если между ними есть 1 pt» (the owner,
      // 2026-11-15).
      final dots = [for (final rect in steps) rect.top];
      expect(dots.length, inExclusiveRange(1, 40 * 10));
      for (var i = 1; i < dots.length; i++) {
        expect(dots[i] - dots[i - 1], greaterThanOrEqualTo(2));
      }
      // The page slid under the map: nothing drawn off it.
      final height = tester.getSize(mapKey).height;
      // One across an edge is drawn and cut there: the map clips its
      // canvas, and a line is half a point.
      expect(strokes.every((rect) => rect.bottom > 0), isTrue);
      expect(strokes.every((rect) => rect.top < height), isTrue);
      expect(at(tester, said, said.length - 1), greaterThan(height));
    });

    // «если по каким-то причинам нет ни Задач, ни Сейчас, показывай
    // Промпты цветом текста» (the owner, 2026-11-15), on the right since
    // «добавим туда линии промптов (прижаты вправо, размер у всех линий
    // одинаковый)» (the owner, 2026-11-26).
    testWidgets('with no task or step, the prompts on the right in the '
        'page\'s text colour', (tester) async {
      final said = [
        for (final entry in talk)
          if (entry.kind == ConversationEntryKind.now)
            ConversationEntry(
              kind: ConversationEntryKind.answer,
              text: entry.text,
              at: entry.at,
            )
          else
            entry,
      ];
      await show(tester, said: said);
      final width = map(tester);
      final strokes = <(Rect, int)>[];
      final whole = Offset.zero & tester.getSize(mapKey);
      expect(
        find.descendant(of: mapKey, matching: find.byType(CustomPaint)),
        paints..everything((method, arguments) {
          final paint = arguments.length > 1 ? arguments[1] : null;
          if (method == #drawRect &&
              paint is Paint &&
              paint.style == PaintingStyle.fill &&
              arguments[0] != whole &&
              arguments[0] != Rect.fromLTWH(0, 0, 1, whole.height) &&
              !isWindow(paint.color)) {
            strokes.add((arguments[0] as Rect, paint.color.toARGB32()));
          }
          return true;
        }),
      );
      // A prompt's band on the page: «цвета линий приведи в соответствие
      // с цветами в истории» (the owner, 2026-11-26).
      final band = promptGround(Theme.of(tester.element(mapKey)).brightness)
          .toARGB32();
      final stroke = (width - 1) / 2;
      expect(strokes, [
        for (var i = 0; i < said.length; i += 2)
          (
            Rect.fromLTWH(
              width - stroke,
              at(tester, said, i),
              stroke,
              highOf(tester, said, i),
            ),
            band,
          ),
      ]);
    });

    // «полоса промпта показывает сейчас только первую строку. сделай все
    // строки промпта» (the owner, 2026-11-26).
    testWidgets('a prompt\'s stroke is as high as all its lines', (
      tester,
    ) async {
      final said = [
        ...talk.take(4),
        ConversationEntry(
          kind: ConversationEntryKind.prompt,
          text: [for (var i = 0; i < 12; i++) 'строка $i'].join('\n'),
          at: DateTime.utc(2026, 11, 12, 11),
        ),
        ...talk.skip(4),
      ];
      await show(tester, said: said);
      final page = conversationPage(said, time: (_) => '10:00');
      final grid = tester.state<MdGridViewState>(find.byType(MdGridView));
      final place = grid.map(
        [page.frames[4].start],
        ends: [page.frames[5].start],
      )!;
      final frame = frameOf(tester);
      final top = frame.mapY(place.at.single!);
      // A point for its first line, the map's scale for each after it.
      final line = mdGridUnder(tester, find.byType(MdGridView)).cellSize.height;
      final high =
          1 + (place.till.single - place.at.single! - line) * frame.scale;
      expect(high, greaterThanOrEqualTo(6.5), reason: 'twelve lines and more');
      final (:strokes, frame: _, window: _, ground: _, rule: _) = drawn(tester);
      final width = map(tester);
      final stroke = (width - 1) / 2;
      expect(
        strokes,
        contains(Rect.fromLTWH(width - stroke, top, stroke, high)),
      );
    });

    // «#196 в карте сделай как у промптов - если ошибка занимает несколько
    // строк, то пусть это будет видно в карте. проверь и цели с шагами -
    // это общий принцип» (the owner, 2026-12-08).
    testWidgets('a task\'s, a step\'s and an error\'s stroke are as high as '
        'all their lines', (tester) async {
      String lines(String word) =>
          [for (var i = 0; i < 12; i++) '$word $i'].join('\n');
      final said = [
        ConversationEntry(
          kind: ConversationEntryKind.task,
          text: lines('задача'),
          at: DateTime.utc(2026, 11, 12, 10),
        ),
        ...talk.take(4),
        ConversationEntry(
          kind: ConversationEntryKind.now,
          text: lines('шаг'),
          at: DateTime.utc(2026, 11, 12, 11),
        ),
        ...talk.skip(4).take(6),
        ConversationEntry(
          kind: ConversationEntryKind.failure,
          text: lines('API Error'),
          at: DateTime.utc(2026, 11, 12, 12),
        ),
        ...talk.skip(10),
      ];
      const task = 0, step = 5, failure = 12;
      await show(tester, said: said);
      final page = conversationPage(said, time: (_) => '10:00');
      final grid = tester.state<MdGridViewState>(find.byType(MdGridView));
      final frame = frameOf(tester);
      final line = mdGridUnder(tester, find.byType(MdGridView)).cellSize.height;
      final width = map(tester);
      final stroke = (width - 1) / 2;
      Rect band(int index, double left, double wide) {
        final place = grid.map(
          [page.frames[index].start],
          ends: [page.frames[index + 1].start],
        )!;
        final high =
            1 + (place.till.single - place.at.single! - line) * frame.scale;
        expect(
          high,
          greaterThanOrEqualTo(6.5),
          reason: 'twelve lines and more',
        );
        return Rect.fromLTWH(left, frame.mapY(place.at.single!), wide, high);
      }

      final (:strokes, frame: _, window: _, ground: _, rule: _) = drawn(tester);
      expect(strokes, contains(band(task, 0, width)));
      expect(strokes, contains(band(step, 0, stroke)));
      expect(strokes, contains(band(failure, 0, stroke)));
    });

    /// An entry of [kind] saying [text].
    ConversationEntry entry(ConversationEntryKind kind, String text) =>
        ConversationEntry(
          kind: kind,
          text: text,
          at: DateTime.utc(2026, 11, 12, 11),
        );

    /// [count] lines of [word].
    String linesSaying(String word, int count) =>
        [for (var i = 0; i < count; i++) '$word $i'].join('\n');

    // At the scale alone two lines of the page came to a point, as high as
    // one line's stroke: an entry of two lines looked like one of a line.
    testWidgets('a stroke of two lines stands taller than one of a line, and '
        'one of three taller still', (tester) async {
      final said = [
        ...talk.take(4),
        entry(ConversationEntryKind.prompt, 'вопрос'),
        entry(ConversationEntryKind.answer, 'ответ'),
        entry(ConversationEntryKind.prompt, linesSaying('вопрос', 2)),
        entry(ConversationEntryKind.answer, 'ответ'),
        entry(ConversationEntryKind.prompt, linesSaying('вопрос', 3)),
        entry(ConversationEntryKind.failure, linesSaying('API Error', 2)),
        entry(ConversationEntryKind.now, linesSaying('шаг', 2)),
        // The agent's own ways after the error: the window gives none of
        // its own (task 208), and the page is [said]'s.
        entry(ConversationEntryKind.suggestions, 'продолжи'),
        ...talk.skip(4),
      ];
      await show(tester, said: said);
      final width = map(tester);
      final stroke = (width - 1) / 2;
      expect(
        [
          for (final index in [4, 6, 8, 9, 10]) linesOf(tester, said, index),
        ],
        [1, 2, 3, 2, 2],
      );
      final (:strokes, frame: _, window: _, ground: _, rule: _) = drawn(tester);
      expect(
        strokes,
        containsAll([
          Rect.fromLTWH(width - stroke, at(tester, said, 4), stroke, 1),
          Rect.fromLTWH(width - stroke, at(tester, said, 6), stroke, 1.5),
          Rect.fromLTWH(width - stroke, at(tester, said, 8), stroke, 2),
          Rect.fromLTWH(0, at(tester, said, 9), stroke, 1.5),
          Rect.fromLTWH(0, at(tester, said, 10), stroke, 1.5),
        ]),
      );
    });

    // «если между ними есть хотя бы 1 pt, то оставляй» (the owner,
    // 2026-11-15): the room is from the bottom of the stroke above, as high
    // as its lines, not from its top.
    testWidgets('a step is set against a tall task or step by the bottom of '
        'its stroke, and a point apart both are drawn', (tester) async {
      final tall = linesSaying('строка', 12);
      // A tall task over its step, a tall step over its task, a tall step
      // over a step, each pair a long way from the next, then a tall step
      // a point over a step: an answer of a line between them.
      final said = [
        ...talk.take(4),
        entry(ConversationEntryKind.task, tall),
        entry(ConversationEntryKind.now, 'шаг под задачей'),
        ...talk.skip(4).take(4),
        entry(ConversationEntryKind.answer, 'ответ'),
        entry(ConversationEntryKind.now, tall),
        entry(ConversationEntryKind.task, 'задача под шагом'),
        ...talk.skip(8).take(4),
        entry(ConversationEntryKind.answer, 'ответ'),
        entry(ConversationEntryKind.now, tall),
        entry(ConversationEntryKind.now, 'шаг под шагом'),
        ...talk.skip(12).take(4),
        entry(ConversationEntryKind.answer, 'ответ'),
        entry(ConversationEntryKind.now, tall),
        entry(ConversationEntryKind.answer, 'ответ'),
        entry(ConversationEntryKind.now, 'шаг в точке'),
        ...talk.skip(16),
      ];
      const taskOver = 4, stepUnder = 5, stepOver = 11, taskUnder = 12;
      const tallStep = 18, nextStep = 19, pointOver = 25, pointUnder = 27;
      await show(tester, said: said);
      await countAll(tester);
      final width = map(tester);
      final stroke = (width - 1) / 2;
      final height = tester.getSize(mapKey).height;
      expect(
        at(tester, said, pointUnder) + 1,
        lessThan(height),
        reason: 'all on the map',
      );
      // Each pair touches: the top of the one under it a point and more
      // under the top of the tall one, short of its bottom.
      for (final (upper, lower) in [
        (taskOver, stepUnder),
        (stepOver, taskUnder),
        (tallStep, nextStep),
      ]) {
        expect(
          at(tester, said, lower) - at(tester, said, upper),
          greaterThanOrEqualTo(6),
        );
        expect(
          at(tester, said, upper) + highOf(tester, said, upper),
          greaterThanOrEqualTo(at(tester, said, lower)),
        );
      }
      // The last pair exactly a point apart.
      expect(
        at(tester, said, pointUnder) -
            (at(tester, said, pointOver) + highOf(tester, said, pointOver)),
        1,
      );
      final (:strokes, frame: _, window: _, ground: _, rule: _) = drawn(tester);
      Rect stepAt(int index) => Rect.fromLTWH(
        0,
        at(tester, said, index),
        stroke,
        highOf(tester, said, index),
      );
      expect(
        strokes,
        containsAll([
          Rect.fromLTWH(
            0,
            at(tester, said, taskOver),
            width,
            highOf(tester, said, taskOver),
          ),
          Rect.fromLTWH(
            0,
            at(tester, said, taskUnder),
            width,
            highOf(tester, said, taskUnder),
          ),
          stepAt(nextStep),
          stepAt(pointOver),
          stepAt(pointUnder),
        ]),
      );
      for (final (what, index) in [
        ('the step under the tall task', stepUnder),
        ('the tall step over its task', stepOver),
        ('the tall step over a step', tallStep),
      ]) {
        expect(
          strokes.where((rect) => rect.left == 0 && rect.width == stroke),
          isNot(contains(stepAt(index))),
          reason: '$what: left out',
        );
      }
    });

    // Codex's review of task 196, round 2: a scroll of a fraction of a point
    // shifted the map by it, the point between two steps came to 0.9999…,
    // and the upper one was left out.
    testWidgets('two steps a point apart are both drawn however far the page '
        'is scrolled', (tester) async {
      final said = [
        entry(ConversationEntryKind.answer, 'ответ'),
        entry(ConversationEntryKind.now, linesSaying('строка', 12)),
        entry(ConversationEntryKind.answer, 'ответ'),
        entry(ConversationEntryKind.now, 'шаг в точке'),
        for (var i = 0; i < 40; i++) ...talk,
      ];
      const upper = 1, lower = 3;
      await show(tester, said: said);
      await countAll(tester);
      final position = scrolled(tester);
      const start = 0.0;
      final stroke = (map(tester) - 1) / 2;
      for (final by in [0.0, 0.3401387345049317, 0.1, 0.7, 1.3]) {
        position.jumpTo(start + by);
        await tester.pump();
        final top = at(tester, said, upper);
        expect(
          at(tester, said, lower) - (top + highOf(tester, said, upper)),
          closeTo(1, 1e-9),
          reason: 'a point apart, scrolled by $by',
        );
        final (:strokes, frame: _, window: _, ground: _, rule: _) = drawn(
          tester,
        );
        for (final (which, index) in [('upper', upper), ('lower', lower)]) {
          final y = at(tester, said, index);
          expect(
            strokes.where(
              (rect) =>
                  rect.left == 0 &&
                  rect.width == stroke &&
                  (rect.top - y).abs() < 1e-9,
            ),
            isNotEmpty,
            reason: 'the $which step drawn, scrolled by $by',
          );
        }
      }
    });

    // A stroke past the map's bottom is no neighbour: a step there hid
    // a tall step above it that the map showed whole, and a task there the
    // step beside it.
    for (final under in [
      ConversationEntryKind.now,
      ConversationEntryKind.task,
    ]) {
      testWidgets('a ${under.name} past the map\'s bottom leaves the tall step '
          'over it drawn', (tester) async {
        // Low on the page, for its slid drawing to take it past the map's
        // bottom.
        final said = [
          for (var i = 0; i < 8; i++) ...talk,
          entry(ConversationEntryKind.answer, 'ответ'),
          entry(ConversationEntryKind.now, linesSaying('строка', 12)),
          entry(under, 'под шагом'),
          for (var i = 0; i < 2; i++) ...talk,
        ];
        const tall = 8 * 40 + 1;
        await show(tester, said: said);
        await countAll(tester);
        final height = tester.getSize(mapKey).height;
        await slide(tester, said, tall + 1, height + 0.25);
        final high = highOf(tester, said, tall);
        expect(high, 6.5);
        final top = at(tester, said, tall);
        // They run together: the one under it is left out by it, were it
        // on the map.
        expect(top + high, greaterThanOrEqualTo(height + 0.25));
        expect(top, inExclusiveRange(0, height - high + 1), reason: 'on it');
        final width = map(tester);
        final (:strokes, frame: _, window: _, ground: _, rule: _) = drawn(
          tester,
        );
        expect(strokes, contains(Rect.fromLTWH(0, top, (width - 1) / 2, high)));
        expect(
          strokes.every((rect) => rect.top < height),
          isTrue,
          reason: 'nothing under the map',
        );
      });
    }

    // One partly on the map is drawn, cut at its edge: a stroke whose top
    // is over the map's top is not left out.
    testWidgets('a tall red stroke across the map\'s top is drawn, cut '
        'there', (tester) async {
      // High on the page, for its slid drawing to take it over the map's
      // top.
      final said = [
        for (var i = 0; i < 2; i++) ...talk,
        entry(ConversationEntryKind.failure, linesSaying('API Error', 12)),
        for (var i = 0; i < 8; i++) ...talk,
      ];
      const failure = 2 * 40;
      await show(tester, said: said);
      await countAll(tester);
      await slide(tester, said, failure, -3);
      final size = tester.getSize(mapKey);
      final red = MdPaint(
        Brightness.light,
        claudeLinks: true,
      ).failure.toARGB32();
      final reds = <Rect>[];
      final painter = find.descendant(
        of: mapKey,
        matching: find.byType(CustomPaint),
      );
      expect(
        painter,
        paints..everything((method, arguments) {
          final paint = arguments.length > 1 ? arguments[1] : null;
          if (method == #drawRect &&
              paint is Paint &&
              paint.color.toARGB32() == red) {
            reds.add(arguments[0] as Rect);
          }
          return true;
        }),
      );
      final width = map(tester);
      expect(reds, [
        Rect.fromLTWH(
          0,
          at(tester, said, failure),
          (width - 1) / 2,
          highOf(tester, said, failure),
        ),
      ]);
      expect(reds.single.top, lessThan(0));
      expect(reds.single.bottom, greaterThan(0));
      expect(painter, paints..clipRect(rect: Offset.zero & size));
    });

    // The last entry ends where the page does: as high as its lines while
    // the page is counted up from its end and once it is counted whole.
    testWidgets('the last entry\'s stroke is as high as its lines before and '
        'after the long page is counted whole', (tester) async {
      // A prompt: an error is no page's last entry since task 208, the
      // ways to go on stand under it.
      final said = [
        for (var i = 0; i < 40; i++) ...talk,
        entry(ConversationEntryKind.prompt, linesSaying('вопрос', 12)),
      ];
      final last = said.length - 1;
      await show(tester, said: said);
      final layout = mdGridUnder(tester, find.byType(MdGridView)).mdLayout!;
      final width = map(tester);
      final stroke = (width - 1) / 2;

      expect(layout.complete, isFalse, reason: 'still counting up');
      expect(linesOf(tester, said, last), 12);
      expect(
        drawn(tester).strokes,
        contains(
          Rect.fromLTWH(width - stroke, at(tester, said, last), stroke, 6.5),
        ),
      );
      await countAll(tester);
      scrolled(tester).jumpTo(textEnd(tester));
      await tester.pump();
      expect(linesOf(tester, said, last), 12);
      expect(
        drawn(tester).strokes,
        contains(
          Rect.fromLTWH(width - stroke, at(tester, said, last), stroke, 6.5),
        ),
      );
    });

    // The review of task 208, finding 4: the case above ended on an error
    // till the window's ways came to stand under one, its red stroke so
    // left unwatched in a page counted in part.
    testWidgets('an error\'s red stroke at the long page\'s end, the '
        'window\'s ways under it, is as high as its lines before and after '
        'the page is counted whole', (tester) async {
      final said = [
        for (var i = 0; i < 40; i++) ...talk,
        entry(ConversationEntryKind.failure, linesSaying('API Error', 12)),
      ];
      final failure = said.length - 1;
      // The page as the view makes it, the window's ways last.
      final shown = failureWaysIn(
        said,
        ways: ['продолжи', 'повтори'],
        recommended: ['продолжи'],
      ).entries;
      expect(shown, hasLength(said.length + 1));
      await show(tester, said: said);
      final grid = tester.widget<MdGridView>(find.byType(MdGridView));
      expect(grid.frames.last.mark, '›', reason: 'the ways under it');
      final layout = mdGridUnder(tester, find.byType(MdGridView)).mdLayout!;
      final width = map(tester);
      Rect drawnRed() {
        final red = MdPaint(
          Brightness.light,
          claudeLinks: true,
        ).failure.toARGB32();
        Rect? rect;
        expect(
          find.descendant(of: mapKey, matching: find.byType(CustomPaint)),
          paints..everything((method, arguments) {
            final paint = arguments.length > 1 ? arguments[1] : null;
            if (method == #drawRect &&
                paint is Paint &&
                paint.color.toARGB32() == red) {
              rect = arguments[0] as Rect;
            }
            return true;
          }),
        );
        return rect!;
      }

      expect(layout.complete, isFalse, reason: 'still counting up');
      expect(linesOf(tester, shown, failure), 12);
      expect(
        drawnRed(),
        Rect.fromLTWH(0, at(tester, shown, failure), (width - 1) / 2, 6.5),
      );
      await countAll(tester);
      scrolled(tester).jumpTo(textEnd(tester));
      await tester.pump();
      expect(linesOf(tester, shown, failure), 12);
      expect(
        drawnRed(),
        Rect.fromLTWH(0, at(tester, shown, failure), (width - 1) / 2, 6.5),
      );
    });

    // The layout counts a long page up from its end a bit at a time; a mark
    // above what is counted had line 0 and stood at the top of the map, all
    // of them in one place, till the count came to it.
    testWidgets('a mark not counted yet is not on the map', (tester) async {
      final said = [
        for (var i = 0; i < 300; i++) ...[
          ConversationEntry(
            kind: ConversationEntryKind.prompt,
            text: 'вопрос $i',
            at: DateTime.utc(2026, 11, 12, 10),
          ),
          ConversationEntry(
            kind: ConversationEntryKind.now,
            text: 'шаг $i',
            at: DateTime.utc(2026, 11, 12, 10),
          ),
        ],
      ];
      await show(tester, said: said);
      final layout = mdGridUnder(tester, find.byType(MdGridView)).mdLayout!;
      expect(layout.complete, isFalse, reason: 'still counting up');
      final page = conversationPage(said, time: (_) => '10:00');
      final grid = tester.state<MdGridViewState>(find.byType(MdGridView));
      final at = grid.map([for (final frame in page.frames) frame.start])!.at;
      expect(at.first, isNull);
      expect(at.last, isNotNull);
      final (:strokes, frame: _, window: _, ground: _, rule: _) = drawn(tester);
      expect(strokes, isNotEmpty);
      expect(strokes.toSet(), hasLength(strokes.length), reason: 'no pile');
      final counted = at.where((at) => at != null).length;
      expect(strokes.length, lessThanOrEqualTo(counted));
      while (!layout.complete) {
        await tester.pump(Duration.zero);
      }
      expect(grid.map([page.frames.first.start])!.at.single, isNotNull);
    });

    // «убери с карты ответы» (the owner, 2026-11-26), where each was a faint
    // band on the left under the steps.
    testWidgets('no answer on the map', (tester) async {
      await show(tester);
      final colours = <int>{};
      expect(
        find.descendant(of: mapKey, matching: find.byType(CustomPaint)),
        paints..everything((method, arguments) {
          final paint = arguments.length > 1 ? arguments[1] : null;
          if (method == #drawRect && paint is Paint) {
            colours.add(paint.color.toARGB32());
          }
          return true;
        }),
      );
      expect(colours, isNotEmpty);
      expect(colours, isNot(contains(answerBand(tester).toARGB32())));
    });

    // «сейчас в беседе мы показываем только ответы. нужен вопрос» (the
    // owner's task 75, 2026-12-03): the picker's question is the agent's
    // words, and the map has none of them.
    testWidgets('no picker\'s question on the map', (tester) async {
      await show(tester, said: talk);
      final answered = drawn(tester).strokes;
      // A view made anew reads its conversation anew.
      await tester.pumpWidget(const SizedBox());
      await show(
        tester,
        said: [
          for (final entry in talk)
            entry.kind == ConversationEntryKind.answer
                ? ConversationEntry(
                    kind: ConversationEntryKind.question,
                    text: entry.text,
                    at: entry.at,
                  )
                : entry,
        ],
      );
      expect(answered, isNotEmpty);
      // Each question, with no prompt of its moment after it, was sent
      // unanswered: the word under it (task 209) moves the strokes down,
      // and adds none.
      expect(drawn(tester).strokes, hasLength(answered.length));
    });

    // «сейчас в ленте во втором вопросе непонятно, что я не ответил. ответа
    // нет, но это не сразу видно. нужно что-то явно написать» (the owner's
    // task 209, 2026-12-10). The helper's book as it keeps the trial's
    // pickers: one answered in part, one sent with none.
    testWidgets('a picker\'s question sent with no answer says so in the '
        'page\'s words', (tester) async {
      final asked = DateTime.utc(2026, 12, 10, 13, 20);
      final sent = DateTime.utc(2026, 12, 10, 13, 25);
      const questions =
          '**Вопрос 1**\nКакой вариант?\n- Первый — А\n\n'
          '**Вопрос 2**\nКакие цвета?\n- Красный — Б';
      final said = [
        ConversationEntry(
          kind: ConversationEntryKind.question,
          text: questions,
          at: asked,
        ),
        ConversationEntry(
          kind: ConversationEntryKind.prompt,
          text: '\u001CВопрос 1 →\u001D Первый',
          at: asked,
        ),
        ConversationEntry(
          kind: ConversationEntryKind.question,
          text: questions,
          at: sent,
        ),
        ConversationEntry(
          kind: ConversationEntryKind.answer,
          text: 'Ответа нет.',
          at: DateTime.utc(2026, 12, 10, 13, 26),
        ),
      ];
      for (final (locale, word) in [
        (const Locale('ru'), 'нет ответа'),
        (const Locale('en'), 'no answer'),
      ]) {
        await tester.pumpWidget(const SizedBox());
        await show(tester, said: said, locale: locale, height: 800);
        final text = tester.widget<MdGridView>(find.byType(MdGridView)).text;
        expect(
          RegExp(RegExp.escape(word)).allMatches(text),
          hasLength(3),
          reason: '$locale: one under the first picker, two under the second',
        );
        expect(text, contains('Первый\n'));
      }
    });

    // «цвета линий приведи в соответствие с цветами в истории» (the owner,
    // 2026-11-26): each stroke in its entry's band on the page, History's
    // own colours from its menu.
    testWidgets('a task, a step and a prompt each in its band\'s colour', (
      tester,
    ) async {
      const colours = (
        line: Color(0xFF3060C0),
        fill: Color(0xFF203040),
        words: Color(0xFFE0E8F0),
      );
      const tasks = (
        line: Color(0xFF40B040),
        fill: Color(0xFF204020),
        words: Color(0xFFC0F0C0),
      );
      final said = tasked(talk);
      await show(tester, said: said, colours: colours, tasks: tasks);
      // Keyed by where a stroke starts and how long it is.
      final colourOf = <(double, double), int>{};
      final whole = Offset.zero & tester.getSize(mapKey);
      final width = map(tester);
      final stroke = (width - 1) / 2;
      expect(
        find.descendant(of: mapKey, matching: find.byType(CustomPaint)),
        paints..everything((method, arguments) {
          final rect = arguments.isEmpty ? null : arguments[0];
          final paint = arguments.length > 1 ? arguments[1] : null;
          if (method == #drawRect &&
              rect is Rect &&
              paint is Paint &&
              paint.style == PaintingStyle.fill &&
              rect != whole &&
              !isWindow(paint.color)) {
            colourOf[(rect.left, rect.width)] = paint.color.toARGB32();
          }
          return true;
        }),
      );
      final brightness = Theme.of(tester.element(mapKey)).brightness;
      expect(colourOf, {
        // The line down its band: «сделай линию Задачи на карте ярче» (the
        // owner, 2026-11-26).
        (0.0, width): tasks.line.toARGB32(),
        // Brighter than its band: «"Сейчас" сделай чуть поярче» (the
        // owner, 2026-11-26).
        (0.0, stroke): historyStep(brightness, tasks.fill).toARGB32(),
        (width - stroke, stroke): colours.fill.toARGB32(),
      });
    });

    // «добавь заодно красную линию в карту Беседы размером как Шаг» (the
    // owner's task 196, 2026-12-08): the error that ended a turn, a stroke
    // in the red of its ∷ on the page.
    for (final brightness in Brightness.values) {
      testWidgets('an error that ended a turn is a stroke as long as a '
          'step\'s, in its ∷\'s red, where it stands, and the steps are left '
          'out as before (${brightness.name})', (tester) async {
        // Right under a step, a point apart at the most, and on its own.
        // The agent's own ways after each: the window gives none of its own
        // after an error (task 208), and both pages are [saying]'s.
        List<ConversationEntry> saying(ConversationEntryKind kind) => [
          ...talk.take(4),
          ConversationEntry(
            kind: kind,
            text: 'API Error: Connection lost mid-response.',
            at: DateTime.utc(2026, 11, 12, 11),
          ),
          ConversationEntry(
            kind: ConversationEntryKind.suggestions,
            text: 'продолжи',
            at: DateTime.utc(2026, 11, 12, 11),
          ),
          ...talk.skip(4).take(20),
          ConversationEntry(
            kind: kind,
            text: 'API Error: Overloaded.',
            at: DateTime.utc(2026, 11, 12, 12),
          ),
          ConversationEntry(
            kind: ConversationEntryKind.suggestions,
            text: 'продолжи',
            at: DateTime.utc(2026, 11, 12, 12),
          ),
          ...talk.skip(24),
        ];
        final failed = saying(ConversationEntryKind.failure);
        final answered = saying(ConversationEntryKind.answer);
        final failures = [
          for (final (index, entry) in failed.indexed)
            if (entry.kind == ConversationEntryKind.failure) index,
        ];

        /// The strokes in the order drawn, each with its colour.
        List<(Rect, int)> strokes(WidgetTester tester) {
          final whole = Offset.zero & tester.getSize(mapKey);
          final drawn = <(Rect, int)>[];
          expect(
            find.descendant(of: mapKey, matching: find.byType(CustomPaint)),
            paints..everything((method, arguments) {
              final paint = arguments.length > 1 ? arguments[1] : null;
              if (method == #drawRect &&
                  paint is Paint &&
                  paint.style == PaintingStyle.fill &&
                  arguments[0] != whole &&
                  !isWindow(paint.color)) {
                drawn.add((arguments[0] as Rect, paint.color.toARGB32()));
              }
              return true;
            }),
          );
          return drawn;
        }

        await show(tester, said: answered, brightness: brightness);
        final before = strokes(tester);
        // A view made anew reads its conversation anew.
        await tester.pumpWidget(const SizedBox());
        await show(tester, said: failed, brightness: brightness);
        expect(Theme.of(tester.element(mapKey)).brightness, brightness);
        final red = MdPaint(brightness, claudeLinks: true).failure.toARGB32();
        final width = map(tester);
        final stroke = (width - 1) / 2;
        final drawn = strokes(tester);
        final reds = [
          for (final (rect, colour) in drawn)
            if (colour == red) rect,
        ];
        expect(reds, [
          for (final index in failures)
            Rect.fromLTWH(
              0,
              at(tester, failed, index),
              stroke,
              highOf(tester, failed, index),
            ),
        ]);
        // The first a point at the most under its step, both drawn, the red
        // over it.
        expect(
          at(tester, failed, failures.first) - at(tester, failed, 3),
          lessThan(2),
        );
        expect(
          drawn.map((stroke) => stroke.$1),
          contains(Rect.fromLTWH(0, at(tester, failed, 3), stroke, 1)),
        );
        expect(
          drawn.skip(drawn.length - reds.length).map((stroke) => stroke.$2),
          [for (final _ in reds) red],
        );
        // Every other stroke as with an answer in its place.
        expect(drawn.where((stroke) => stroke.$2 != red).toList(), before);
      });
    }

    testWidgets('a press between the strokes takes the part in sight there', (
      tester,
    ) async {
      await show(tester, said: talk);
      final position = scrolled(tester);
      final top = tester.getTopLeft(mapKey);
      // Over the short page drawn on the map's bottom, away from every
      // stroke.
      final first = strokeOf(tester, 0);
      expect(first, greaterThan(10));
      await tester.tapAt(top + Offset(5, first / 2));
      await tester.pump();
      expect(position.pixels, 0, reason: 'as near the top as it goes');

      // The window, at the page's start now, taken along to the map's
      // bottom from a stroke in it: the page at its end, the last line on
      // the bottom, not past it.
      await tester.dragFrom(
        top + Offset(5, strokeOf(tester, 0) + 0.5),
        const Offset(0, 200),
      );
      await tester.pump();
      expect(position.pixels, textEnd(tester));
    });

    // «на карте на указателе не выделяй строку истории, а показывай всё
    // окно (текущее окно прячь). тултип убери» (the owner, 2026-11-26).
    // «текущее окно с карты не убирай. окно под указателем показывай в виде
    // контура без фона» (the owner, 2026-11-26).
    testWidgets('under the pointer an outline stands where a press there '
        'takes the part in sight, its middle on the pointer, the window '
        'kept', (tester) async {
      await show(tester, said: talk);
      final position = scrolled(tester);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      final width = map(tester);
      final here = sightsOf(tester).single;
      // On a step, on a prompt, on an answer's band and off the strokes.
      for (final (what, point) in [
        ('a step', Offset(5, strokeOf(tester, 3) + 1)),
        ('a prompt', Offset(width - 1, strokeOf(tester, 4) + 0.5)),
        (
          'between the strokes',
          Offset(5, (strokeOf(tester, 20) + strokeOf(tester, 21)) / 2),
        ),
      ]) {
        final frame = frameOf(tester);
        await mouse.moveTo(tester.getTopLeft(mapKey) + point);
        await tester.pump();
        expect(sightsOf(tester), [here], reason: '$what: the window kept');
        final sights = sightsOf(tester, outlined: true);
        expect(sights, hasLength(1), reason: '$what: an outline');
        expect(
          find.byKey(const ValueKey('conversation-map-says')),
          findsNothing,
          reason: '$what: no words beside the map',
        );
        await tester.tapAt(tester.getTopLeft(mapKey) + point);
        await tester.pump();
        expect(
          sights.single.top,
          moreOrLessEquals(frame.mapY(position.pixels) + 0.5),
          reason: '$what: where the press took the page',
        );
        expect(
          sights.single.height,
          moreOrLessEquals(frame.windowHeight - 1),
          reason: '$what: the whole window',
        );
        // Not to a stroke's entry: «не выравнивай окно на карте» (the
        // owner, 2026-11-26).
        // Within half a line of it, its top on a whole line.
        final cell = mdGridUnder(tester, find.byType(MdGridView)).cellSize;
        expect(
          sights.single.center.dy,
          closeTo(point.dy, cell.height * frame.scale / 2 + 1e-9),
          reason: '$what: its middle on the pointer',
        );
        await mouse.moveTo(Offset.zero);
        await tester.pump();
        position.jumpTo(textEnd(tester));
        await tester.pump();
      }
      // Off the map, the window alone.
      expect(sightsOf(tester).single, here);
      expect(sightsOf(tester, outlined: true), isEmpty);
    });

    // «сделай скролл по карте быстрее, чем в истории» (the owner,
    // 2026-11-26).
    testWidgets('the wheel and the trackpad over the map take the page four '
        'times as far as over the page', (tester) async {
      await show(tester, said: talk);
      final position = scrolled(tester);
      final middle = tester.getCenter(mapKey);
      var from = position.pixels;
      tester.binding.handlePointerEvent(
        PointerScrollEvent(position: middle, scrollDelta: const Offset(0, -40)),
      );
      await tester.pump();
      expect(from - position.pixels, moreOrLessEquals(4 * 40), reason: 'wheel');

      final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
      await pad.panZoomStart(middle);
      await pad.panZoomUpdate(middle, pan: const Offset(0, 30));
      await tester.pump();
      from = position.pixels;
      await pad.panZoomUpdate(middle, pan: const Offset(0, 50));
      await tester.pump();
      expect(
        from - position.pixels,
        moreOrLessEquals(4 * 20),
        reason: 'trackpad',
      );
      await pad.panZoomEnd();
      await tester.pump();
    });

    // «сейчас скролл на карте работает рывками, а в истории он плавный,
    // не прерывается, когда я перестаю скроллить, а плавно доезжает» (the
    // owner, 2026-11-27): the trackpad over the map drags the page as over
    // the page, one scroll till the fingers leave and a fling after.
    testWidgets('the trackpad over the map flings the page on as over the '
        'page, keeps it still under resting fingers, and two fingers down '
        'stop the fling', (tester) async {
      await show(tester, said: talk);
      final position = scrolled(tester);
      final middle = tester.getCenter(mapKey);
      var at = Duration.zero;
      Future<TestGesture> flick(Offset by) async {
        final pad = await tester.createGesture(
          kind: PointerDeviceKind.trackpad,
        );
        await pad.panZoomStart(middle, timeStamp: at);
        var pan = Offset.zero;
        for (var i = 0; i < 6; i++) {
          at += const Duration(milliseconds: 8);
          pan += by;
          await pad.panZoomUpdate(middle, pan: pan, timeStamp: at);
          await tester.pump(const Duration(milliseconds: 8));
        }
        return pad;
      }

      // Resting on the trackpad, the page stays where the fingers took it:
      // no scroll's end under them, nor a line it is taken on to.
      final resting = await flick(const Offset(0, 7));
      final still = position.pixels;
      expect(still, lessThan(textEnd(tester)), reason: 'moved');
      // Frame by frame: a line the page was taken on to moved it in them.
      for (var i = 0; i < 25; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(position.pixels, still, reason: 'under resting fingers');
      expect(position.isScrollingNotifier.value, isTrue, reason: 'one scroll');
      await resting.panZoomEnd(timeStamp: at += const Duration(seconds: 1));
      await tester.pumpAndSettle();

      // Flicked, it goes on after the fingers leave, and comes to rest.
      final pad = await flick(const Offset(0, 10));
      await pad.panZoomEnd(timeStamp: at += const Duration(milliseconds: 8));
      final left = position.pixels;
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 100));
      expect(position.pixels, lessThan(left), reason: 'flung on');

      // Two fingers down again stop it where it is.
      final stop = await tester.createGesture(kind: PointerDeviceKind.trackpad);
      await stop.panZoomStart(middle, timeStamp: at);
      await tester.pump(const Duration(milliseconds: 16));
      final held = position.pixels;
      await tester.pump(const Duration(milliseconds: 200));
      expect(position.pixels, held, reason: 'held');
      await stop.panZoomEnd(timeStamp: at += const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    // The tabs hand a gesture to what is under them: task 445's follows the
    // same table to its end, over the tabs or not.
    testWidgets('a wide table under the tabs follows the trackpad over '
        'them, the page still', (tester) async {
      const tabs = ValueKey('the tabs');
      final wide = [
        '| ${[for (var i = 0; i < 40; i++) 'c$i'].join(' | ')} |',
        '|${List.filled(40, '---').join('|')}|',
        for (var r = 0; r < 60; r++)
          '| ${[for (var i = 0; i < 40; i++) 'v$i'].join(' | ')} |',
      ].join('\n');
      final said = [
        entries.first,
        ConversationEntry(
          kind: ConversationEntryKind.answer,
          text: wide,
          at: DateTime.utc(2026, 11, 12, 11),
        ),
      ];
      await show(
        tester,
        said: said,
        tabs: const SizedBox(key: tabs, width: 200, height: 40),
      );
      final position = scrolled(tester)..jumpTo(200);
      await tester.pump();
      final render = mdGridUnder(tester, find.byType(MdGridView));
      final table = render.mdLayout!.line(12).node;
      expect(render.mdLayout!.sideways(table), isTrue);
      final over = tester.getCenter(find.byKey(tabs));
      final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
      await pad.panZoomStart(over);
      await pad.panZoomUpdate(over, pan: const Offset(-30, 9));
      await pad.panZoomUpdate(over, pan: const Offset(-60, 40));
      await tester.pump();
      expect(render.sidewaysOf(table), 60);
      expect(position.pixels, 200);
      await pad.panZoomEnd();
      await tester.pumpAndSettle();
      expect(render.sidewaysOf(table), 60);
      expect(position.pixels, 200);
    });

    testWidgets('the view taken away under the trackpad over the map lets '
        'the page go', (tester) async {
      await show(tester, said: talk);
      final middle = tester.getCenter(mapKey);
      final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
      await pad.panZoomStart(middle);
      for (var i = 1; i <= 6; i++) {
        await pad.panZoomUpdate(middle, pan: Offset(0, 7.0 * i));
        await tester.pump(const Duration(milliseconds: 8));
      }
      await tester.pumpWidget(const SizedBox());
      await pad.panZoomEnd();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('past the page\'s end, the part in sight stays on the map', (
      tester,
    ) async {
      // «при скролле вниз за нижнюю границы окно сейчас выходит за пределы
      // окна истории» (the owner, 2026-11-16): the page springs past its
      // end, and the frame went past the map's bottom with it.
      await show(tester, said: talk);
      final position = scrolled(tester);
      final height = tester.getSize(mapKey).height;
      Rect? frame() {
        Rect? rect;
        expect(
          find.descendant(of: mapKey, matching: find.byType(CustomPaint)),
          paints..everything((method, arguments) {
            if (method == #drawRect &&
                isWindow((arguments[1] as Paint).color)) {
              rect = arguments[0] as Rect;
            }
            return true;
          }),
        );
        return rect;
      }

      final atEnd = frame()!;
      position.jumpTo(position.maxScrollExtent + 120);
      await tester.pump();
      expect(frame(), atEnd);
      expect(atEnd.bottom, lessThanOrEqualTo(height));
      position.jumpTo(-120);
      await tester.pump();
      expect(frame()!.top, greaterThanOrEqualTo(0));
    });

    testWidgets('a page that fits has nothing on its map', (tester) async {
      await show(tester, said: talk.take(2).toList());
      expect(
        find.descendant(of: mapKey, matching: find.byType(CustomPaint)),
        isNot(paints..rect()),
      );
    });
  });

  // «добавить в Историю фильтрацию: вся переписка / только сводка сессии /
  // только задачи сессии», «промпты четвёртым фильтром», «при нажатии
  // открывать это место в Истории» (the owner, 2026-11-16).
  group('filtered', () {
    ConversationEntry entry(ConversationEntryKind kind, String text, int at) =>
        ConversationEntry(
          kind: kind,
          text: text,
          at: DateTime.utc(2026, 11, 16, 10, at),
        );
    final mixed = [
      entry(ConversationEntryKind.prompt, 'промпт один', 0),
      entry(ConversationEntryKind.task, 'задача один', 1),
      entry(ConversationEntryKind.answer, 'ответ один', 2),
      entry(ConversationEntryKind.now, 'сейчас один', 3),
      entry(ConversationEntryKind.prompt, 'промпт два', 4),
      entry(ConversationEntryKind.answer, 'ответ два', 5),
    ];
    String text(WidgetTester tester) =>
        tester.widget<MdGridView>(find.byType(MdGridView)).text;

    testWidgets('a page shows the entries of its filter alone', (tester) async {
      final said = {
        HistoryFilter.all: [
          'промпт один',
          'задача один',
          'ответ один',
          'сейчас один',
          'промпт два',
          'ответ два',
        ],
        HistoryFilter.tasks: ['задача один', 'сейчас один'],
        HistoryFilter.prompts: ['промпт один', 'промпт два'],
      };
      // «Сводка» is no filter since «из фильтров убери кнопку сводки» (the
      // owner, 2026-11-28): the summary alone is a height of History's.
      expect(HistoryFilter.values, [
        HistoryFilter.all,
        HistoryFilter.tasks,
        HistoryFilter.prompts,
      ]);
      expect(HistoryFilter.fromName('summary'), HistoryFilter.all);
      for (final MapEntry(key: filter, value: shown) in said.entries) {
        await show(tester, said: mixed, filter: filter);
        final page = text(tester);
        for (final each in mixed) {
          expect(
            page.contains(each.text),
            shown.contains(each.text),
            reason: '${each.text} under ${filter.name}',
          );
        }
      }
    });

    testWidgets('a step stands right under its task and the step before it', (
      tester,
    ) async {
      // «строки "Сейчас" прижми друг к другу и своей Задаче» (the owner,
      // 2026-11-16).
      final said = [
        entry(ConversationEntryKind.task, 'задача', 0),
        entry(ConversationEntryKind.now, 'шаг один', 1),
        entry(ConversationEntryKind.now, 'шаг два', 2),
        entry(ConversationEntryKind.prompt, 'промпт', 3),
        entry(ConversationEntryKind.now, 'шаг три', 4),
        entry(ConversationEntryKind.task, 'задача два', 5),
      ];
      await show(tester, said: said);
      final layout = mdGridUnder(tester, find.byType(MdGridView)).mdLayout!;
      final page = conversationPage(said, time: (_) => '');
      int line(int index) => layout.lineOfNodeAt(page.frames[index].start);
      expect(line(1) - line(0), 1, reason: 'under its task');
      expect(line(2) - line(1), 1, reason: 'under the step before it');
      expect(line(3) - line(2), 2, reason: 'a prompt a line apart');
      expect(line(4) - line(3), 2, reason: 'a step after a prompt too');
      expect(line(5) - line(4), 2, reason: 'and the next task');
    });

    // A turn the owner did not start ended on a report the session gave
    // other ways or none for: the ways above it are spent, unless they are
    // the field's still, as after a quiet turn (task 437, the review's
    // finding 1).
    test(
      'an answer after the ways spends them unless the field keeps them',
      () {
        final said = [
          entry(ConversationEntryKind.answer, 'ревью идёт', 0),
          entry(ConversationEntryKind.suggestions, 'что там с ревью?', 1),
          entry(ConversationEntryKind.answer, 'ревью чистое. запушить?', 2),
        ];
        bool spent({List<String>? latest}) =>
            waysSpent(said, 1, working: false, latest: latest);
        expect(spent(latest: const []), isTrue, reason: 'none now');
        expect(spent(latest: const ['запушь']), isTrue, reason: 'others now');
        expect(
          spent(latest: const [' что там с ревью? ']),
          isFalse,
          reason: 'a quiet turn kept them',
        );
        expect(spent(), isFalse, reason: 'no list given: as before');
        final page = conversationPage(
          said,
          time: (_) => '10:00',
          latestWays: const ['запушь'],
        );
        expect(page.frames[1].ink & MdInk.quiet, isNot(0));
        final kept = conversationPage(
          said,
          time: (_) => '10:00',
          latestWays: const ['что там с ревью?'],
        );
        expect(kept.frames[1].ink & MdInk.quiet, 0);
      },
    );

    // «добавь подсказки в историю. после выбора подсказки помечай тусклым.
    // когда агент уйдёт работать, все помечай тусклым, но не удаляй из
    // истории» (the owner, 2026-11-26).
    test('the ways to go on stand a line each, quiet once chosen or spent', () {
      final said = [
        entry(ConversationEntryKind.answer, 'готово', 0),
        entry(ConversationEntryKind.suggestions, 'да, собери\nпочини тесты', 1),
      ];
      MdFrame ways(
        List<ConversationEntry> said, {
        Set<String> chosen = const {},
        bool working = false,
      }) => conversationPage(
        said,
        time: (_) => '10:00',
        chosen: chosen,
        working: working,
      ).frames[1];
      final page = conversationPage(said, time: (_) => '10:00');
      expect(
        page.text.substring(page.frames[1].start),
        'да, собери  \nпочини тесты',
      );
      // In History's colour quieted: «подсказки - цвет из палитры для
      // истории. при нажатии и после запуска - обычные серые» (the owner,
      // 2026-11-27), «и сделай их все приглушёнными» (2026-11-29).
      const lit = MdInk.said | MdInk.quiet;
      final first = page.text.indexOf('да, собери');
      final start = page.text.indexOf('почини тесты');
      final fresh = ways(said);
      expect(fresh.mark, '›');
      expect(fresh.aside, isNull, reason: 'no time of their own');
      expect(fresh.ink & MdInk.quiet, 0);
      expect(fresh.spans, [
        (start: first, end: first + 'да, собери'.length, ink: lit),
        (start: start, end: start + 'почини тесты'.length, ink: lit),
      ]);

      // The way chosen alone grey.
      final chosen = ways(said, chosen: {'почини тесты'});
      expect(chosen.ink & MdInk.quiet, 0);
      expect(chosen.spans, [
        (start: start, end: start + 'почини тесты'.length, ink: MdInk.quiet),
        (start: first, end: first + 'да, собери'.length, ink: lit),
      ]);

      // All of them once the agent works, or the owner wrote after them.
      expect(ways(said, working: true).ink & MdInk.quiet, isNot(0));
      expect(ways(said, working: true).spans, isEmpty);
      final after = [...said, entry(ConversationEntryKind.prompt, 'сам', 2)];
      expect(ways(after).ink & MdInk.quiet, isNot(0));
      // Kept on the page all the same.
      expect(conversationPage(after, time: (_) => '').frames, hasLength(3));

      // The same ways under the next answer: the latest alone lit, «не
      // вижу подсказок» (the owner, 2026-11-27).
      final again = [
        ...said,
        entry(ConversationEntryKind.answer, 'проверил', 2),
        entry(ConversationEntryKind.suggestions, 'да, собери\nпочини тесты', 3),
      ];
      final twice = conversationPage(again, time: (_) => '10:00').frames;
      expect(twice[1].ink & MdInk.quiet, isNot(0));
      expect(twice[3].ink & MdInk.quiet, 0);
    });

    // «как будто у подсказок пропали звездочки у рекомендуемых» (the owner,
    // 2026-11-27).
    test('a way recommended wears a star, a draft a pencil, as the field '
        'had them', () {
      final said = [
        entry(ConversationEntryKind.answer, 'готово', 0),
        entry(ConversationEntryKind.suggestions, 'да, собери\nпочини тесты', 1),
      ];
      final page = conversationPage(
        said,
        time: (_) => '',
        recommended: const ['да, собери'],
        drafts: const ['почини тесты'],
        chosen: const {'почини тесты'},
      );
      expect(
        page.text.substring(page.frames[1].start),
        '★ да, собери  \n✎ почини тесты',
      );
      final start = page.text.indexOf('✎');
      final star = page.text.indexOf('★');
      const lit = MdInk.said | MdInk.quiet;
      expect(page.frames[1].spans, [
        (start: start, end: start + '✎ почини тесты'.length, ink: MdInk.quiet),
        (start: star, end: star + '★ да, собери'.length, ink: lit),
      ]);
    });

    // «у подсказок - если есть хоть один со значком, сдвигай все без
    // значком на два символа вправо» (the owner, 2026-11-27).
    test('with one way signed, a way with no sign stands two cells further '
        'in; with none signed, none does', () {
      final said = [
        entry(ConversationEntryKind.answer, 'готово', 0),
        entry(ConversationEntryKind.suggestions, 'да, собери\nпочини тесты', 1),
      ];
      String ways({List<String> recommended = const []}) {
        final page = conversationPage(
          said,
          time: (_) => '',
          recommended: recommended,
        );
        return page.text.substring(page.frames[1].start);
      }

      expect(
        ways(recommended: const ['да, собери']),
        '★ да, собери  \n\u00A0\u00A0почини тесты',
      );
      expect(ways(), 'да, собери  \nпочини тесты');
    });

    testWidgets('a click on a way under its star hands the way alone', (
      tester,
    ) async {
      final taken = <(String, bool)>[];
      void take(String text, {required bool send, Object? list}) =>
          taken.add((text, send));
      chosenWays.offer(session.id, take);
      addTearDown(() => chosenWays.withdraw(session.id, take));
      final said = [
        entry(ConversationEntryKind.answer, 'готово', 0),
        entry(ConversationEntryKind.suggestions, 'да, собери\nпочини тесты', 1),
      ];
      final starred = AgentSession.fromJson({
        ...agentSessionJson(state: 'idleInferred'),
        'conversation': {'key': 'claude:abc', 'length': 60},
        'summary': {
          'now': 'жду',
          'suggestions': ['да, собери', 'почини тесты'],
          'recommended': ['да, собери', 'почини тесты'],
          'at': '2026-11-13T06:40:00.000Z',
        },
      });
      await show(tester, said: said, of: starred);
      final view = tester.state<MdGridViewState>(find.byType(MdGridView));
      final grid = tester.getRect(find.byType(MdGridView));
      final cell = mdGridUnder(tester, find.byType(MdGridView)).cellSize;
      final page = conversationPage(
        said,
        time: (_) => '',
        recommended: const ['да, собери', 'почини тесты'],
      );
      final ways = view.linesBetween(page.frames[1].start, null)!;
      // Near the end of the second line: past where it would end unstarred.
      await tester.tapAt(
        Offset(
          grid.left + (2 + '★ почини тест'.length) * cell.width,
          grid.top + ways.top + 1.5 * cell.height,
        ),
        kind: PointerDeviceKind.mouse,
      );
      expect(taken, [('почини тесты', true)]);
    });

    testWidgets('a way chosen at the console goes quiet in History', (
      tester,
    ) async {
      final said = [
        entry(ConversationEntryKind.answer, 'готово', 0),
        entry(ConversationEntryKind.suggestions, 'да, собери\nпочини тесты', 1),
      ];
      // The session's latest list, the field's under the console: given
      // before the answer they stand under.
      final listed = AgentSession.fromJson({
        ...agentSessionJson(state: 'idleInferred'),
        'conversation': {'key': 'claude:abc', 'length': 60},
        'summary': {
          'now': 'жду',
          'suggestions': ['да, собери', 'почини тесты'],
          'at': '2026-11-16T09:59:00.000Z',
          'suggestions_at': '2026-11-16T09:59:00.000Z',
        },
      });
      final list = listed.summary!.suggestionsAt;
      expect(list, isNotNull);
      await show(tester, said: said, of: listed);
      MdFrame ways() =>
          tester.widget<MdGridView>(find.byType(MdGridView)).frames[1];
      bool grey(MdFrame frame) =>
          frame.spans.any((span) => span.ink == MdInk.quiet);
      expect(grey(ways()), isFalse);
      // As the field chooses one: of the summary's list.
      chosenWays.choose(session.id, 'да, собери', list: list);
      await tester.pump();
      expect(
        ways().spans.where((span) => span.ink == MdInk.quiet),
        hasLength(1),
      );

      // The agent at work: every way quiet.
      await show(
        tester,
        said: said,
        of: AgentSession.fromJson({
          ...agentSessionJson(state: 'working'),
          'conversation': {'key': 'claude:abc', 'length': 60},
        }),
      );
      expect(ways().ink & MdInk.quiet, isNot(0));
    });

    // «какой смысл в подсказках, если они не нажимаются?» (the owner,
    // 2026-11-26).
    testWidgets('a click on a way hands it to the console, as the field does', (
      tester,
    ) async {
      final taken = <(String, bool)>[];
      void take(String text, {required bool send, Object? list}) =>
          taken.add((text, send));
      chosenWays.offer(session.id, take);
      addTearDown(() => chosenWays.withdraw(session.id, take));
      final said = [
        entry(ConversationEntryKind.answer, 'готово', 0),
        entry(ConversationEntryKind.suggestions, 'да, собери\nпочини тесты', 1),
      ];
      await show(tester, said: said);
      final view = tester.state<MdGridViewState>(find.byType(MdGridView));
      final grid = tester.getRect(find.byType(MdGridView));
      final cell = mdGridUnder(tester, find.byType(MdGridView)).cellSize;
      final page = conversationPage(said, time: (_) => '');
      final ways = view.linesBetween(page.frames[1].start, null)!;
      Offset way(int line) => Offset(
        grid.left + 6 * cell.width,
        grid.top + ways.top + (line + 0.5) * cell.height,
      );

      await tester.tapAt(way(1), kind: PointerDeviceKind.mouse);
      expect(taken, [('почини тесты', true)]);

      // Command held: into the prompt, a line of its own.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.tapAt(way(0), kind: PointerDeviceKind.mouse);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      expect(taken.last, ('да, собери\n', false));

      // The answer above takes no press.
      await tester.tapAt(
        Offset(way(0).dx, grid.top + ways.top - 1.5 * cell.height),
        kind: PointerDeviceKind.mouse,
      );
      expect(taken, hasLength(2));

      // Past its words, the line's empty rest takes no press: «сделай
      // подсказки кнопками не на всю ширину» (the owner, 2026-11-29).
      final past = Offset(
        grid.left + (6 + 'почини тесты'.length) * cell.width,
        way(1).dy,
      );
      await tester.tapAt(past, kind: PointerDeviceKind.mouse);
      expect(taken, hasLength(2));

      // Its words under the pointer lit, to say they are pressed, not the
      // whole line.
      final lit = find.byKey(const ValueKey('conversation-way-lit'));
      expect(lit, isNot(paints..rect()));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(way(1));
      await tester.pump();
      final words = view.wordsAcross(
        way(1),
        page.frames[1].start,
        page.text.length,
      )!;
      expect(
        words.right - words.left,
        moreOrLessEquals('почини тесты'.length * cell.width),
      );
      expect(
        lit,
        paints..rect(
          rect: Rect.fromLTRB(
            words.left - grid.left,
            ways.top + cell.height,
            words.right - grid.left,
            ways.top + 2 * cell.height,
          ),
        ),
      );
      await mouse.moveTo(past);
      await tester.pump();
      expect(lit, isNot(paints..rect()));
    });

    // «при наведении указателя на многострочную подсказку её строки
    // подсвечиваются независимо друг от друга … Ожидается: подсказка — одна
    // кнопка, и наведение подсвечивает её целиком, все строки разом» (the
    // owner's task 223, 2026-12-08).
    testWidgets('a long way is one button: lit and pressed whole on any of '
        'its lines, its neighbours apart', (tester) async {
      final taken = <(String, bool)>[];
      void take(String text, {required bool send, Object? list}) =>
          taken.add((text, send));
      chosenWays.offer(session.id, take);
      addTearDown(() => chosenWays.withdraw(session.id, take));
      const long =
          'собери приложение, прогони все проверки и покажи окно, '
          'когда сборка закончится';
      final list = ['да, собери', long, 'почини тесты'];
      final said = [
        entry(ConversationEntryKind.answer, 'готово', 0),
        entry(ConversationEntryKind.suggestions, list.join('\n'), 1),
      ];
      final starred = AgentSession.fromJson({
        ...agentSessionJson(state: 'idleInferred'),
        'conversation': {'key': 'claude:abc', 'length': 60},
        'summary': {
          'now': 'жду',
          'suggestions': list,
          'recommended': [long],
          'at': '2026-11-13T06:40:00.000Z',
        },
      });
      await show(tester, width: 320, said: said, of: starred);
      final view = tester.state<MdGridViewState>(find.byType(MdGridView));
      final grid = tester.getRect(find.byType(MdGridView));
      final cell = mdGridUnder(tester, find.byType(MdGridView)).cellSize;
      final page = conversationPage(said, time: (_) => '', recommended: [long]);
      final ways = view.linesBetween(page.frames[1].start, null)!;
      // The first and the last way a line each, the long one between them.
      final count = ((ways.bottom - ways.top) / cell.height).round() - 2;
      expect(count, greaterThan(1), reason: 'the long way wraps');
      expect(
        mdGridDrawn(tester, find.byType(MdGridView)),
        contains(contains('★ собери')),
        reason: 'the long way wears its star',
      );
      Offset at(int line) => Offset(
        grid.left + 8 * cell.width,
        grid.top + ways.top + (line + 0.5) * cell.height,
      );

      final lit = find.byKey(const ValueKey('conversation-way-lit'));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      List<Rect> litRects() {
        final rects = <Rect>[];
        expect(
          lit,
          paints..everything((method, arguments) {
            if (method == #drawRect) rects.add(arguments[0] as Rect);
            return true;
          }),
        );
        return rects;
      }

      // On any of its lines, all of them lit, and none of the others'.
      for (var line = 1; line <= count; line++) {
        await mouse.moveTo(at(line));
        await tester.pump();
        final rects = litRects();
        expect(rects, hasLength(count), reason: 'over its line $line');
        for (final (index, rect) in rects.indexed) {
          expect(
            rect.top,
            moreOrLessEquals(ways.top + (index + 1) * cell.height),
          );
          expect(rect.height, moreOrLessEquals(cell.height));
        }
      }
      // Its neighbours, a line each, lit alone.
      for (final line in [0, count + 1]) {
        await mouse.moveTo(at(line));
        await tester.pump();
        final rects = litRects();
        expect(rects, hasLength(1), reason: 'over line $line');
        expect(
          rects.single.top,
          moreOrLessEquals(ways.top + line * cell.height),
        );
      }

      // A press on its second line or on its last hands it whole.
      await tester.tapAt(at(2), kind: PointerDeviceKind.mouse);
      await tester.tapAt(at(count), kind: PointerDeviceKind.mouse);
      expect(taken, [(long, true), (long, true)]);
      // With Command, into the prompt.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.tapAt(at(2), kind: PointerDeviceKind.mouse);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      expect(taken.last, ('$long\n', false));
    });

    // The same task: a long way's lines wrap under its first word, not
    // under its star, as a long answer to a question of permission does
    // (task 195); the ways beside it stay where they stood.
    testWidgets('a long way wraps under its first word, starred or not, its '
        'neighbours in their place', (tester) async {
      const long =
          'собери приложение, прогони все проверки и покажи окно, '
          'когда сборка закончится';
      final list = ['да, собери', long, 'почини тесты'];
      final said = [
        entry(ConversationEntryKind.answer, 'готово', 0),
        entry(ConversationEntryKind.suggestions, list.join('\n'), 1),
      ];
      AgentSession of({List<String> recommended = const []}) =>
          AgentSession.fromJson({
            ...agentSessionJson(state: 'idleInferred'),
            'conversation': {'key': 'claude:abc', 'length': 60},
            'summary': {
              'now': 'жду',
              'suggestions': list,
              'recommended': recommended,
              'at': '2026-11-13T06:40:00.000Z',
            },
          });
      for (final (recommended, first) in [
        (<String>[long], '★ собери приложение'),
        (<String>[], 'собери приложение'),
      ]) {
        await show(
          tester,
          width: 320,
          said: said,
          of: of(recommended: recommended),
        );
        final lines = [
          for (final line in mdGridDrawn(tester, find.byType(MdGridView)))
            line.replaceAll(' ', ' '),
        ];
        final start = lines.indexWhere((line) => line.contains(first));
        expect(start, isNot(-1), reason: '$recommended');
        final words = lines[start].indexOf('собери приложение');
        final next = lines[start + 1];
        expect(next.trim(), isNot(startsWith('почини')), reason: 'it wraps');
        expect(
          next.length - next.trimLeft().length,
          words,
          reason: '$recommended: «$next» under «${lines[start]}»',
        );
        // The ways beside it: their words in the column of its words.
        expect(lines[start - 1].indexOf('да, собери'), words);
        final after = lines.indexWhere((line) => line.contains('почини'));
        expect(lines[after].indexOf('почини'), words);
      }
    });

    // Task 489: the pointer still, the page or the agent moved on under it.
    testWidgets('the hand over a way goes with it, scrolled away or spent', (
      tester,
    ) async {
      void take(String text, {required bool send, Object? list}) {}
      chosenWays.offer(session.id, take);
      addTearDown(() => chosenWays.withdraw(session.id, take));
      final said = [
        ...entries,
        entry(
          ConversationEntryKind.suggestions,
          'да, собери\nпочини тесты',
          99,
        ),
      ];
      await show(tester, said: said);
      final grid = find.byType(MdGridView);
      final render = mdGridUnder(tester, grid);
      final cell = render.cellSize;
      final drawn = mdGridDrawn(tester, grid);
      final line = drawn.indexWhere((line) => line.contains('почини тесты'));
      final way =
          tester.getTopLeft(grid) +
          Offset(6 * cell.width, (line + 0.5) * cell.height);
      final mouse = await tester.createGesture(
        pointer: 1,
        kind: PointerDeviceKind.mouse,
      );
      await mouse.addPointer(location: way);
      addTearDown(mouse.removePointer);
      Future<void> settled() async {
        await tester.pumpAndSettle();
        await tester.pump();
      }

      MouseCursor? cursor() =>
          RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1);
      await settled();
      expect(cursor(), SystemMouseCursors.click);

      Future<void> wheel(double by) async {
        final pointer = TestPointer(1, PointerDeviceKind.mouse)..hover(way);
        await tester.sendEventToBinding(pointer.scroll(Offset(0, by)));
        await settled();
      }

      await wheel(-5 * cell.height);
      expect(cursor(), isNot(SystemMouseCursors.click), reason: 'wheel up');
      await wheel(50 * cell.height);
      expect(cursor(), SystemMouseCursors.click, reason: 'wheel down');

      Future<void> pan(double by) async {
        final pad = await tester.createGesture(
          kind: PointerDeviceKind.trackpad,
        );
        await pad.panZoomStart(way);
        await pad.panZoomUpdate(way, pan: Offset(0, by));
        await pad.panZoomEnd();
        await settled();
      }

      await pan(5 * cell.height);
      expect(cursor(), isNot(SystemMouseCursors.click), reason: 'pan up');
      await pan(-50 * cell.height);
      expect(cursor(), SystemMouseCursors.click, reason: 'pan down');

      await show(
        tester,
        said: said,
        of: AgentSession.fromJson({
          ...agentSessionJson(state: 'working'),
          'conversation': {'key': 'claude:abc', 'length': 60},
        }),
      );
      await tester.pump();
      expect(cursor(), isNot(SystemMouseCursors.click), reason: 'at work');
    });

    testWidgets('ways the owner went on from stay but take no press', (
      tester,
    ) async {
      // «прошлые варианты подсказок пусть остаются, но не будут кнопками»
      // (the owner, 2026-11-29).
      final taken = <(String, bool)>[];
      void take(String text, {required bool send, Object? list}) =>
          taken.add((text, send));
      chosenWays.offer(session.id, take);
      addTearDown(() => chosenWays.withdraw(session.id, take));
      final said = [
        entry(ConversationEntryKind.answer, 'готово', 0),
        entry(ConversationEntryKind.suggestions, 'да, собери\nпочини тесты', 1),
        entry(ConversationEntryKind.prompt, 'да, собери', 2),
        entry(ConversationEntryKind.answer, 'собрал', 3),
        entry(ConversationEntryKind.suggestions, 'покажи\nзакоммить', 4),
      ];
      await show(tester, said: said);
      final view = tester.state<MdGridViewState>(find.byType(MdGridView));
      final grid = tester.getRect(find.byType(MdGridView));
      final cell = mdGridUnder(tester, find.byType(MdGridView)).cellSize;
      final page = conversationPage(said, time: (_) => '');
      Offset wayOf(int frame) {
        final next = frame + 1 < page.frames.length
            ? page.frames[frame + 1].start
            : null;
        final lines = view.linesBetween(page.frames[frame].start, next)!;
        return Offset(
          grid.left + 6 * cell.width,
          grid.top + lines.top + 0.5 * cell.height,
        );
      }

      expect(page.text, contains('да, собери'));
      await tester.tapAt(wayOf(1), kind: PointerDeviceKind.mouse);
      expect(taken, isEmpty, reason: 'the ways before a prompt are spent');
      await tester.tapAt(wayOf(4), kind: PointerDeviceKind.mouse);
      expect(taken, [('покажи', true)]);
    });

    // «нажимать старые подсказки через Cmd-click» (the owner, 2026-12-01).
    // «при нажатии на команду, блокировать все остальные подсказки. если
    // промпт не пустой, блокировать команды» (the owner's task 495).
    testWidgets('a way blocked by what is written is quiet and takes no '
        'click, with Command neither', (tester) async {
      final taken = <(String, bool)>[];
      void take(String text, {required bool send, Object? list}) =>
          taken.add((text, send));
      String? written;
      chosenWays.offer(session.id, take, written: () => written);
      addTearDown(() => chosenWays.withdraw(session.id, take));
      final said = [
        entry(ConversationEntryKind.answer, 'готово', 0),
        entry(ConversationEntryKind.suggestions, 'да, собери\n/clear', 1),
      ];
      await show(tester, said: said);
      final view = tester.state<MdGridViewState>(find.byType(MdGridView));
      final grid = tester.getRect(find.byType(MdGridView));
      final cell = mdGridUnder(tester, find.byType(MdGridView)).cellSize;
      final page = conversationPage(said, time: (_) => '');
      final lines = view.linesBetween(page.frames[1].start, null)!;
      Offset way(int line) => Offset(
        grid.left + 4 * cell.width,
        grid.top + lines.top + (line + 0.5) * cell.height,
      );
      // The ways drawn fainter than one chosen, by their place in the list:
      // «сейчас они не отличаются от заблокированных» (the owner at the
      // show).
      List<int> off() {
        final frame = tester
            .widget<MdGridView>(find.byType(MdGridView))
            .frames[1];
        final starts = [frame.start, frame.start + 'да, собери'.length + 3];
        return [
          for (final (index, start) in starts.indexed)
            if (frame.spans.any(
              (span) => span.start == start && span.ink == MdInk.off,
            ))
              index,
        ];
      }

      Future<List<(String, bool)>> pressed(int line) async {
        taken.clear();
        await tester.tapAt(way(line), kind: PointerDeviceKind.mouse);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.tapAt(way(line), kind: PointerDeviceKind.mouse);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pump(const Duration(milliseconds: 500));
        return [...taken];
      }

      Future<void> write(String? text) async {
        written = text;
        chosenWays.writtenChanged();
        await tester.pump();
        await tester.pump();
      }

      expect(off(), isEmpty);
      expect(await pressed(1), [('/clear', true), ('/clear\n', false)]);

      await write('почини');
      expect(off(), [1]);
      expect(await pressed(1), isEmpty);
      expect(await pressed(0), hasLength(2), reason: 'phrases still gather');

      await write('/rename имя');
      expect(off(), [0, 1]);
      expect(await pressed(0), isEmpty);
      expect(await pressed(1), isEmpty);

      // The hand under a still pointer goes and comes with the block.
      final lit = find.byKey(const ValueKey('conversation-way-lit'));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(way(0));
      await tester.pump();
      expect(lit, isNot(paints..rect()));
      await write(null);
      expect(off(), isEmpty);
      expect(lit, paints..rect());
      await write('/clear');
      expect(lit, isNot(paints..rect()));
      await write(null);
      expect(await pressed(0), hasLength(2));
    });

    test('every list has its blocked ways fainter, spent too', () {
      final said = [
        entry(ConversationEntryKind.suggestions, 'да\n/clear', 0),
        entry(ConversationEntryKind.answer, 'готово', 1),
        entry(ConversationEntryKind.suggestions, 'да\n/clear', 2),
      ];
      List<int> inks(int index, {bool working = false}) => [
        for (final span in conversationPage(
          said,
          time: (_) => '',
          chosen: const {'да'},
          blocked: const {'/clear'},
          working: working,
        ).frames[index].spans)
          span.ink,
      ];
      expect(inks(0), [MdInk.off], reason: 'the rest quiet by the frame');
      expect(inks(2), [MdInk.quiet, MdInk.off]);
      expect(inks(2, working: true), [MdInk.off]);
    });

    test('a blocked way is fainter than a chosen one, in either look', () {
      for (final brightness in Brightness.values) {
        final glyphs = MdGlyphs(MdPaint(brightness), TextScaler.noScaling);
        // As far from the ground as [timeQuieting] measures it.
        double grey(Color c) => (c.r + c.g + c.b) / 3;
        final ground = grey(consoleTheme(brightness).background);
        double apart(int ink) =>
            (grey(glyphs.styleOf(ink).color!) - ground).abs();
        expect(apart(MdInk.off), lessThan(apart(MdInk.quiet) * 0.75));
        expect(apart(MdInk.off), greaterThan(0.15));
        expect(
          glyphs.styleOf(MdInk.quiet | MdInk.off).color,
          glyphs.styleOf(MdInk.off).color,
        );
      }
    });

    // «сначала /rename, потом „принимаю“»: two presses on one list.
    test('a command spends the ways only once the agent says something', () {
      final list = entry(ConversationEntryKind.suggestions, 'да', 1);
      bool spent(List<ConversationEntry> after, {bool working = false}) =>
          waysSpent([list, ...after], 0, working: working);
      final command = entry(ConversationEntryKind.prompt, '/rename имя', 2);
      expect(spent([command]), isFalse);
      expect(spent([entry(ConversationEntryKind.prompt, '! ls', 2)]), isFalse);
      expect(spent([command], working: true), isTrue);
      expect(
        spent([command, entry(ConversationEntryKind.now, 'шаг', 3)]),
        isFalse,
      );
      expect(
        spent([command, entry(ConversationEntryKind.answer, 'готово', 3)]),
        isTrue,
      );
      expect(
        spent([command, entry(ConversationEntryKind.prompt, 'да', 3)]),
        isTrue,
      );
      expect(
        spent([entry(ConversationEntryKind.prompt, '/Users/a/b глянь', 2)]),
        isTrue,
        reason: 'a path is words',
      );
    });

    testWidgets('a spent way takes a click with Command, into the prompt', (
      tester,
    ) async {
      final taken = <(String, bool)>[];
      void take(String text, {required bool send, Object? list}) =>
          taken.add((text, send));
      chosenWays.offer(session.id, take);
      addTearDown(() => chosenWays.withdraw(session.id, take));
      final said = [
        entry(ConversationEntryKind.answer, 'готово', 0),
        entry(ConversationEntryKind.suggestions, 'да, собери\nпочини тесты', 1),
        entry(ConversationEntryKind.prompt, 'да, собери', 2),
        entry(ConversationEntryKind.answer, 'собрал', 3),
        entry(ConversationEntryKind.suggestions, 'покажи\nзакоммить', 4),
      ];
      await show(tester, said: said);
      final view = tester.state<MdGridViewState>(find.byType(MdGridView));
      final grid = tester.getRect(find.byType(MdGridView));
      final cell = mdGridUnder(tester, find.byType(MdGridView)).cellSize;
      final page = conversationPage(said, time: (_) => '');
      final lines = view.linesBetween(
        page.frames[1].start,
        page.frames[2].start,
      )!;
      final spent = Offset(
        grid.left + 6 * cell.width,
        grid.top + lines.top + 1.5 * cell.height,
      );

      final lit = find.byKey(const ValueKey('conversation-way-lit'));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(spent);
      await tester.pump();
      expect(lit, isNot(paints..rect()), reason: 'no Command, no button');

      // Command pressed over it: lit, as a way to press is.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      expect(lit, paints..rect());
      await tester.tapAt(spent, kind: PointerDeviceKind.mouse);
      expect(taken, [('почини тесты\n', false)]);

      // Let go: out again, the hand too, and a plain click takes nothing.
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      expect(lit, isNot(paints..rect()));
      expect(
        // A mouse of a test is device 1.
        RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
        isNot(SystemMouseCursors.click),
      );
      await tester.tapAt(spent, kind: PointerDeviceKind.mouse);
      expect(taken, hasLength(1));

      // The pointer gone off the page: Command lights nothing it left.
      await mouse.moveTo(Offset(spent.dx, grid.bottom + 20));
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      expect(lit, isNot(paints..rect()));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();

      // Nor what a drag set out from: Command lights where it ended, the
      // answer above, and no way.
      await mouse.moveTo(spent);
      await tester.pump();
      await mouse.down(spent);
      await mouse.moveTo(Offset(spent.dx, grid.top + lines.top - cell.height));
      await mouse.up();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      expect(lit, isNot(paints..rect()));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      expect(taken, hasLength(1));
    });

    // «в подсказках не открывать ссылки и файлы» (the owner's task 66,
    // 2026-12-02): a link or a path in a way's words is no link. Before,
    // a Command-click on one opened it and let the way be.
    testWidgets('a Command-click on a link or a path in a way takes the way', (
      tester,
    ) async {
      final room = Directory.systemTemp.createTempSync('saqlume-ways');
      addTearDown(() => room.deleteSync(recursive: true));
      final note = '${room.path}/notes.md';
      File(note).writeAsStringSync('# notes\n');
      final taken = <(String, bool)>[];
      void take(String text, {required bool send, Object? list}) =>
          taken.add((text, send));
      chosenWays.offer(session.id, take);
      addTearDown(() => chosenWays.withdraw(session.id, take));
      opener.opened.clear();
      beeps = 0;
      final said = [
        entry(ConversationEntryKind.answer, 'готово', 0),
        entry(
          ConversationEntryKind.suggestions,
          'https://example.org/check\n$note',
          1,
        ),
        entry(ConversationEntryKind.prompt, 'почини тесты', 2),
        entry(ConversationEntryKind.answer, 'починил', 3),
        entry(
          ConversationEntryKind.suggestions,
          'https://example.org/next\n$note',
          4,
        ),
      ];
      // Tall enough for the ways to stay in sight however long the
      // temporary folder's path, which wraps (codex's review of task 196).
      await show(tester, said: said, height: 600);
      final view = tester.state<MdGridViewState>(find.byType(MdGridView));
      final grid = tester.getRect(find.byType(MdGridView));
      final render = mdGridUnder(tester, find.byType(MdGridView));
      final cell = render.cellSize;
      final page = conversationPage(said, time: (_) => '');
      // The way's [line] in [frame], at its eighth column: in the address,
      // in the path.
      Offset wayOf(int frame, int line) {
        final next = frame + 1 < page.frames.length
            ? page.frames[frame + 1].start
            : null;
        final lines = view.linesBetween(page.frames[frame].start, next)!;
        final at = Offset(
          grid.left + 8 * cell.width,
          grid.top + lines.top + (line + 0.5) * cell.height,
        );
        expect(grid.contains(at), isTrue, reason: 'way $frame:$line in sight');
        return at;
      }

      // Command over the address points no link.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: wayOf(4, 0));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      expect(render.pointed, isNull);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();

      // A spent way and the latest alike.
      for (final (frame, line) in [(1, 0), (1, 1), (4, 0), (4, 1)]) {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.tapAt(wayOf(frame, line), kind: PointerDeviceKind.mouse);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(taken, [
        ('https://example.org/check\n', false),
        ('$note\n', false),
        ('https://example.org/next\n', false),
        ('$note\n', false),
      ]);
      expect(opener.opened, isEmpty);
      expect(beeps, 0);

      // A plain click on the latest sends it.
      taken.clear();
      await tester.tapAt(wayOf(4, 1), kind: PointerDeviceKind.mouse);
      expect(taken, [(note, true)]);
      expect(opener.opened, isEmpty);
    });

    /// The middle of [part] in the page's line that holds [words], on the
    /// screen.
    Offset onWords(WidgetTester tester, String words, String part) {
      final render = mdGridUnder(tester, find.byType(MdGridView));
      final layout = render.mdLayout!;
      final lines = [for (var i = 0; i < layout.lineCount; i++) layout.line(i)];
      final line = lines.singleWhere((line) => line.text.contains(words));
      final unit =
          line.text.indexOf(words) + words.indexOf(part) + part.length ~/ 2;
      return render.localToGlobal(
        Offset(
          render.left + (line.columns[unit] + 0.5) * render.cellSize.width,
          (lines.indexOf(line) + 0.5) * render.cellSize.height -
              scrolled(tester).pixels,
        ),
      );
    }

    Future<void> commandTap(WidgetTester tester, Offset at) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.tapAt(at, kind: PointerDeviceKind.mouse);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump(const Duration(milliseconds: 500));
    }

    // «в подсказки надо вернуть ссылки на задачи» (the owner's task 622,
    // 2026-12-29): task 66 took them away with the addresses and paths.
    testWidgets("a Command-click on a task's number in a way opens the task, "
        'on its other words takes the way', (tester) async {
      final taken = <(String, bool)>[];
      void take(String text, {required bool send, Object? list}) =>
          taken.add((text, send));
      String? written;
      chosenWays.offer(session.id, take, written: () => written);
      addTearDown(() => chosenWays.withdraw(session.id, take));
      opener.opened.clear();
      beeps = 0;
      final tasks = _Tasks({3: 'Heading', 5: 'Other'})
        ..routines.add('whats-new')
        ..names = [
          MdLinkName(
            'tez',
            own: false,
            target: (number) => trackerTaskAddress(number, project: '/w/tez'),
          ),
        ];
      await show(
        tester,
        said: [
          entry(ConversationEntryKind.answer, 'готово', 0),
          entry(ConversationEntryKind.suggestions, 'прошлая #5 тут', 1),
          entry(ConversationEntryKind.prompt, 'дальше', 2),
          entry(ConversationEntryKind.answer, 'сделал', 3),
          entry(
            ConversationEntryKind.suggestions,
            'возьми #3 сейчас\nглянь tez#41 потом\nпусти @whats-new снова\n'
            'нет #77 тут',
            4,
          ),
        ],
        trackerTasks: tasks,
        height: 600,
      );

      await commandTap(tester, onWords(tester, 'возьми #3 сейчас', '#3'));
      await commandTap(tester, onWords(tester, 'глянь tez#41 потом', 'tez#41'));
      await commandTap(
        tester,
        onWords(tester, 'пусти @whats-new снова', '@whats-new'),
      );
      expect(tasks.opened, [3]);
      expect(tasks.elsewhere, [('/w/tez', const TrackerNumber(41))]);
      expect(tasks.openedRoutines, ['whats-new']);
      // A spent way's too.
      await commandTap(tester, onWords(tester, 'прошлая #5 тут', '#5'));
      expect(tasks.opened, [3, 5]);
      expect(taken, isEmpty, reason: 'the ways are let be');

      // The other words, and a number the tracker does not know, are the
      // way's.
      await commandTap(tester, onWords(tester, 'возьми #3 сейчас', 'возьми'));
      await commandTap(tester, onWords(tester, 'нет #77 тут', '#77'));
      await commandTap(tester, onWords(tester, 'прошлая #5 тут', 'прошлая'));
      expect(taken, [
        ('возьми #3 сейчас\n', false),
        ('нет #77 тут\n', false),
        ('прошлая #5 тут\n', false),
      ]);

      // A plain click on the number sends the way, a spent one's nothing.
      taken.clear();
      await tester.tapAt(
        onWords(tester, 'возьми #3 сейчас', '#3'),
        kind: PointerDeviceKind.mouse,
      );
      await tester.tapAt(
        onWords(tester, 'прошлая #5 тут', '#5'),
        kind: PointerDeviceKind.mouse,
      );
      expect(taken, [('возьми #3 сейчас', true)]);

      // A way blocked by a command written takes no click, its number does.
      taken.clear();
      written = '/clear';
      chosenWays.writtenChanged();
      await tester.pump();
      await tester.pump();
      await commandTap(tester, onWords(tester, 'возьми #3 сейчас', '#3'));
      await commandTap(tester, onWords(tester, 'возьми #3 сейчас', 'возьми'));
      expect(taken, isEmpty);
      expect(tasks.opened, [3, 5, 3]);
      expect(opener.opened, isEmpty);
      expect(beeps, 0);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    // The review of task 622: the grid remembers Command from the press, the
    // ways read it again as the button went up, and the way was sent.
    testWidgets('Command let go before the button counts as held', (
      tester,
    ) async {
      final taken = <(String, bool)>[];
      void take(String text, {required bool send, Object? list}) =>
          taken.add((text, send));
      chosenWays.offer(session.id, take);
      addTearDown(() => chosenWays.withdraw(session.id, take));
      final tasks = _Tasks({3: 'Heading'});
      await show(
        tester,
        said: [
          entry(ConversationEntryKind.answer, 'готово', 0),
          entry(ConversationEntryKind.suggestions, 'возьми #3 сейчас', 1),
        ],
        trackerTasks: tasks,
      );
      Future<void> press(String part, {required bool before}) async {
        final at = onWords(tester, 'возьми #3 сейчас', part);
        const meta = LogicalKeyboardKey.metaLeft;
        if (before) await tester.sendKeyDownEvent(meta);
        final mouse = await tester.startGesture(
          at,
          kind: PointerDeviceKind.mouse,
        );
        await (before
            ? tester.sendKeyUpEvent(meta)
            : tester.sendKeyDownEvent(meta));
        await tester.pump();
        await mouse.up();
        if (!before) await tester.sendKeyUpEvent(meta);
        await mouse.removePointer();
        await tester.pump(const Duration(milliseconds: 500));
      }

      await press('#3', before: true);
      expect(tasks.opened, [3]);
      expect(taken, isEmpty);
      await press('возьми', before: true);
      expect(taken, [('возьми #3 сейчас\n', false)]);
      // Command pressed after the button is no Command-click.
      taken.clear();
      await press('#3', before: false);
      expect(taken, [('возьми #3 сейчас', true)]);
      expect(tasks.opened, [3]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('on Linux a Ctrl-click opens the number of a way and takes '
        'the way on its other words', (tester) async {
      final taken = <(String, bool)>[];
      void take(String text, {required bool send, Object? list}) =>
          taken.add((text, send));
      chosenWays.offer(session.id, take);
      addTearDown(() => chosenWays.withdraw(session.id, take));
      final tasks = _Tasks({3: 'Heading'});
      await show(
        tester,
        said: [
          entry(ConversationEntryKind.answer, 'готово', 0),
          entry(ConversationEntryKind.suggestions, 'возьми #3 сейчас', 1),
        ],
        trackerTasks: tasks,
      );
      for (final (key, part) in [
        (LogicalKeyboardKey.controlLeft, '#3'),
        (LogicalKeyboardKey.controlLeft, 'возьми'),
        (LogicalKeyboardKey.metaLeft, 'возьми'),
      ]) {
        await tester.sendKeyDownEvent(key);
        await tester.tapAt(
          onWords(tester, 'возьми #3 сейчас', part),
          kind: PointerDeviceKind.mouse,
        );
        await tester.sendKeyUpEvent(key);
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(tasks.opened, [3]);
      expect(taken, [('возьми #3 сейчас\n', false)]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    // The review of task 622: `tez` and the `#41` below it made one link to
    // tez's task, and a number in a file's name was a task's.
    testWidgets("a number links neither with the way above it nor in a "
        "path", (tester) async {
      final tasks = _Tasks({41: 'Own', 42: 'Next'})
        ..names = [
          MdLinkName(
            'tez',
            own: false,
            target: (number) => trackerTaskAddress(number, project: '/w/tez'),
          ),
        ];
      await show(
        tester,
        said: [
          entry(ConversationEntryKind.answer, 'готово', 0),
          entry(
            ConversationEntryKind.suggestions,
            'проверь tez\n#41 возьми\nоткрой docs/report-#41.md\n'
            'открой #41/README.md\nсравни tez #41 и #41/42\nзакрой #42.',
            1,
          ),
        ],
        trackerTasks: tasks,
        height: 600,
      );
      final layout = mdGridUnder(tester, find.byType(MdGridView)).mdLayout!;
      String linked(String words) {
        final line = [for (var i = 0; i < layout.lineCount; i++) layout.line(i)]
            .singleWhere((line) => line.text.contains(words));
        return [
          for (var unit = 0; unit < line.text.length; unit++)
            line.inks[unit] & MdInk.link != 0 ? line.text[unit] : ' ',
        ].join().trim();
      }

      expect(linked('проверь tez'), '');
      expect(linked('#41 возьми'), '#41');
      expect(linked('docs/report'), '');
      expect(linked('README'), '');
      expect(linked('сравни'), 'tez #41   #41');
      expect(linked('закрой'), '#42');
      await commandTap(tester, onWords(tester, '#41 возьми', '#41'));
      expect(tasks.opened, [41]);
      expect(tasks.elsewhere, isEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets("with Command over a task's number in a way the link is "
        'pointed, not the way lit', (tester) async {
      void take(String text, {required bool send, Object? list}) {}
      chosenWays.offer(session.id, take);
      addTearDown(() => chosenWays.withdraw(session.id, take));
      await show(
        tester,
        said: [
          entry(ConversationEntryKind.answer, 'готово', 0),
          entry(ConversationEntryKind.suggestions, 'возьми #3 сейчас', 1),
        ],
        trackerTasks: _Tasks({3: 'Heading'}),
      );
      final render = mdGridUnder(tester, find.byType(MdGridView));
      final lit = find.byKey(const ValueKey('conversation-way-lit'));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(onWords(tester, 'возьми #3 сейчас', '#3'));
      await tester.pump();
      expect(lit, paints..rect(), reason: 'a plain click takes the way');

      // Command pressed and let go under the still pointer.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      expect(lit, isNot(paints..rect()));
      expect(render.pointed, isNotNull);
      expect(
        RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
        SystemMouseCursors.click,
      );
      await mouse.moveTo(onWords(tester, 'возьми #3 сейчас', 'возьми'));
      await tester.pump();
      expect(lit, paints..rect());
      expect(render.pointed, isNull);
      await mouse.moveTo(onWords(tester, 'возьми #3 сейчас', '#3'));
      await tester.pump();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      expect(lit, paints..rect());
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets("a way's numbers are drawn as links, its address and path as "
        'words, and a command run with ! as typed', (tester) async {
      await show(
        tester,
        said: [
          entry(ConversationEntryKind.answer, 'готово', 0),
          entry(
            ConversationEntryKind.suggestions,
            'возьми #3 и https://c.d и docs/b.md\n! echo #3\n/rename sq #3',
            1,
          ),
        ],
        trackerTasks: _Tasks({3: 'Heading'}),
      );
      final layout = mdGridUnder(tester, find.byType(MdGridView)).mdLayout!;
      final linked = [
        for (var i = 0; i < layout.lineCount; i++)
          if (layout.line(i) case final line)
            [
              for (var unit = 0; unit < line.text.length; unit++)
                if (line.inks[unit] & MdInk.link != 0) line.text[unit],
            ].join(),
      ];
      expect(linked.where((words) => words.isNotEmpty), ['#3', '#3']);
      final command = [
        for (var i = 0; i < layout.lineCount; i++) layout.line(i).text,
      ].indexWhere((text) => text.contains('echo'));
      expect(linked[command], isEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    // Ways can read as a table, and a Command-click in a table takes its
    // cell: on a way, it takes the way alone, on its address or not.
    testWidgets('a Command-click on a way drawn as a table takes no cell', (
      tester,
    ) async {
      final taken = <(String, bool)>[];
      void take(String text, {required bool send, Object? list}) =>
          taken.add((text, send));
      chosenWays.offer(session.id, take);
      addTearDown(() => chosenWays.withdraw(session.id, take));
      opener.opened.clear();
      beeps = 0;
      const address = 'https://example.org/check';
      final said = [
        entry(ConversationEntryKind.answer, 'готово', 0),
        entry(
          ConversationEntryKind.suggestions,
          '| file |\n| --- |\n| $address |',
          1,
        ),
      ];
      await show(tester, said: said, height: 600);
      final render = mdGridUnder(tester, find.byType(MdGridView));
      final layout = render.mdLayout!;
      final rows = [for (var i = 0; i < layout.lineCount; i++) layout.line(i)];
      // The middle of [words] in its row of the table.
      Offset at(String words) {
        final row = rows.singleWhere(
          (row) => row.table != null && row.text.contains(words),
        );
        final column = row.columns[row.text.indexOf(words) + words.length ~/ 2];
        return render.localToGlobal(
          Offset(
            render.left + (column + 0.5) * render.cellSize.width,
            (rows.indexOf(row) + 0.5) * render.cellSize.height -
                scrolled(tester).pixels,
          ),
        );
      }

      for (final words in [address, 'file']) {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.tapAt(at(words), kind: PointerDeviceKind.mouse);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(taken, [('| $address |\n', false), ('| file |\n', false)]);
      expect(render.cells, isEmpty);
      expect(opener.opened, isEmpty);
      expect(beeps, 0);
    });

    // «команда /end не работает как кнопка» (the owner, 2026-12-01): a
    // command looks like a path, and a path is a link to a Command-click.
    testWidgets('a command like a path, /end, is a way to press', (
      tester,
    ) async {
      final taken = <(String, bool)>[];
      void take(String text, {required bool send, Object? list}) =>
          taken.add((text, send));
      chosenWays.offer(session.id, take);
      addTearDown(() => chosenWays.withdraw(session.id, take));
      opener.opened.clear();
      final said = [
        entry(ConversationEntryKind.answer, 'готово', 0),
        entry(ConversationEntryKind.suggestions, '/end\nпочини тесты', 1),
        entry(ConversationEntryKind.prompt, 'почини тесты', 2),
        entry(ConversationEntryKind.answer, 'починил', 3),
        entry(ConversationEntryKind.suggestions, '/end\nзакоммить', 4),
      ];
      await show(tester, said: said);
      final view = tester.state<MdGridViewState>(find.byType(MdGridView));
      final grid = tester.getRect(find.byType(MdGridView));
      final cell = mdGridUnder(tester, find.byType(MdGridView)).cellSize;
      final page = conversationPage(said, time: (_) => '');
      Offset endOf(int frame) {
        final next = frame + 1 < page.frames.length
            ? page.frames[frame + 1].start
            : null;
        final lines = view.linesBetween(page.frames[frame].start, next)!;
        return Offset(
          grid.left + (MdFrame.lead + 2.5) * cell.width,
          grid.top + lines.top + 0.5 * cell.height,
        );
      }

      beeps = 0;
      await tester.tapAt(endOf(4), kind: PointerDeviceKind.mouse);
      expect(taken, [('/end', true)]);
      for (final frame in [4, 1]) {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.tapAt(endOf(frame), kind: PointerDeviceKind.mouse);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(taken, [('/end', true), ('/end\n', false), ('/end\n', false)]);
      expect(opener.opened, isEmpty);
      expect(beeps, 0, reason: 'no path named /end to beep at');
    });

    testWidgets("a spent way that comes under a pointer standing still takes "
        "Command at once", (tester) async {
      final taken = <(String, bool)>[];
      void take(String text, {required bool send, Object? list}) =>
          taken.add((text, send));
      chosenWays.offer(session.id, take);
      addTearDown(() => chosenWays.withdraw(session.id, take));
      final said = [
        entry(ConversationEntryKind.answer, 'готово', 0),
        entry(ConversationEntryKind.suggestions, 'да, собери\nпочини тесты', 1),
        entry(ConversationEntryKind.prompt, 'да, собери', 2),
      ];
      // The pointer stands where the page will come, before it does.
      tester.view
        ..physicalSize = const Size(600, 300)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const SizedBox());
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: const Offset(1, 1));
      await show(tester, said: said);
      final view = tester.state<MdGridViewState>(find.byType(MdGridView));
      final grid = tester.getRect(find.byType(MdGridView));
      final cell = mdGridUnder(tester, find.byType(MdGridView)).cellSize;
      final page = conversationPage(said, time: (_) => '');
      final lines = view.linesBetween(
        page.frames[1].start,
        page.frames[2].start,
      )!;
      final spent = Offset(
        grid.left + 6 * cell.width,
        grid.top + lines.top + 0.5 * cell.height,
      );
      await mouse.moveTo(spent);
      await tester.pumpWidget(const SizedBox());
      await show(tester, said: said);
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      expect(
        find.byKey(const ValueKey('conversation-way-lit')),
        paints..rect(),
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    });

    testWidgets('with the agent at work its last ways take a click with '
        'Command alone', (tester) async {
      final taken = <(String, bool)>[];
      void take(String text, {required bool send, Object? list}) =>
          taken.add((text, send));
      chosenWays.offer(session.id, take);
      addTearDown(() => chosenWays.withdraw(session.id, take));
      final said = [
        entry(ConversationEntryKind.answer, 'готово', 0),
        entry(ConversationEntryKind.suggestions, 'да, собери\nпочини тесты', 1),
      ];
      await show(
        tester,
        said: said,
        of: AgentSession.fromJson({
          ...agentSessionJson(state: 'working'),
          'conversation': {'key': 'claude:abc', 'length': 60},
        }),
      );
      final view = tester.state<MdGridViewState>(find.byType(MdGridView));
      final grid = tester.getRect(find.byType(MdGridView));
      final cell = mdGridUnder(tester, find.byType(MdGridView)).cellSize;
      final page = conversationPage(said, time: (_) => '');
      final ways = view.linesBetween(page.frames[1].start, null)!;
      final first = Offset(
        grid.left + 6 * cell.width,
        grid.top + ways.top + 0.5 * cell.height,
      );
      await tester.tapAt(first, kind: PointerDeviceKind.mouse);
      expect(taken, isEmpty);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.tapAt(first, kind: PointerDeviceKind.mouse);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      expect(taken, [('да, собери\n', false)]);
    });

    // The owner's task 208: «после ошибок предлагать подсказку, чтобы
    // продолжить», «только "продолжи", а не "продолжай"» (2026-12-08).
    group('after an error that ended a turn', () {
      const ways = '★ продолжи  \n  повтори';

      /// The page's frames, as the grid has them.
      List<MdFrame> frames(WidgetTester tester) =>
          tester.widget<MdGridView>(find.byType(MdGridView)).frames;

      /// The words of [frame] of the page, to the next one's start.
      String wordsOf(WidgetTester tester, int frame) {
        final all = frames(tester);
        return text(tester).substring(
          all[frame].start,
          frame + 1 < all.length ? all[frame + 1].start - 2 : null,
        );
      }

      /// A point on [line] of the ways at [frame] of the page, in their
      /// words.
      Offset wayAt(WidgetTester tester, int frame, int line) {
        final all = frames(tester);
        final view = tester.state<MdGridViewState>(find.byType(MdGridView));
        final grid = tester.getRect(find.byType(MdGridView));
        final cell = mdGridUnder(tester, find.byType(MdGridView)).cellSize;
        final lines = view.linesBetween(
          all[frame].start,
          frame + 1 < all.length ? all[frame + 1].start : null,
        )!;
        return Offset(
          grid.left + 6 * cell.width,
          grid.top + lines.top + (line + 0.5) * cell.height,
        );
      }

      testWidgets('the window\'s two ways stand right under it, «продолжи» '
          'starred, as the agent\'s ways stand', (tester) async {
        await show(
          tester,
          said: [
            entry(ConversationEntryKind.prompt, 'собери', 0),
            entry(ConversationEntryKind.failure, 'API Error: Overloaded.', 1),
          ],
        );
        expect(frames(tester), hasLength(3));
        expect(frames(tester)[2].mark, '›');
        expect(wordsOf(tester, 2), ways);
        expect(frames(tester)[2].ink & MdInk.quiet, 0, reason: 'not spent');

        // The session's task and step after the error leave the turn ended
        // on it: the ways under the error, above them. A view made anew
        // reads its conversation anew.
        await tester.pumpWidget(const SizedBox());
        await show(
          tester,
          said: [
            entry(ConversationEntryKind.prompt, 'собери', 0),
            entry(ConversationEntryKind.failure, 'API Error: Overloaded.', 1),
            entry(ConversationEntryKind.task, 'сборка', 2),
            entry(ConversationEntryKind.now, 'собираю', 3),
          ],
        );
        expect(frames(tester).map((frame) => frame.mark), [
          '❯',
          '∷',
          '›',
          '◆',
          '◇',
        ]);
        expect(wordsOf(tester, 2), ways);
      });

      // Task 344: a turn Claude Code cut stays where it was cut, red as an
      // API error, in the window's words of who cut it, with the window's
      // ways under it, after the next prompt too.
      testWidgets('a turn Claude Code cut stands red in its place, said in '
          'the window\'s words, the window\'s ways under it', (tester) async {
        await show(
          tester,
          said: [
            entry(ConversationEntryKind.prompt, 'собери', 0),
            entry(ConversationEntryKind.cut, 'interrupt.permission_denied', 1),
            entry(ConversationEntryKind.prompt, 'продолжи', 2),
            entry(ConversationEntryKind.cut, 'interrupt.other', 3),
          ],
        );
        expect(frames(tester).map((frame) => frame.mark), [
          '❯',
          '∷',
          '›',
          '❯',
          '∷',
          '›',
        ]);
        expect(wordsOf(tester, 1), 'ход оборвался: отказ в разрешении');
        expect(wordsOf(tester, 4), 'ход оборвал Claude Code');
        for (final frame in [1, 4]) {
          expect(frames(tester)[frame].ink, MdInk.failure);
          expect(frames(tester)[frame].markInk, MdInk.failure);
        }
        expect(wordsOf(tester, 2), ways);
        expect(frames(tester)[2].ink & MdInk.quiet, isNot(0), reason: 'spent');
        expect(wordsOf(tester, 5), ways);
        expect(frames(tester)[5].ink & MdInk.quiet, 0, reason: 'not spent');
      });

      testWidgets('in another language the cuts read before say it in its '
          'words', (tester) async {
        final said = [
          entry(ConversationEntryKind.prompt, 'build it', 0),
          entry(ConversationEntryKind.cut, 'interrupt.permission_denied', 1),
          entry(ConversationEntryKind.cut, 'interrupt.other', 2),
        ];
        await show(tester, said: said);
        expect(wordsOf(tester, 1), 'ход оборвался: отказ в разрешении');
        // The same page, its language changed: nothing read again.
        await show(tester, said: said, locale: const Locale('en'));
        expect(wordsOf(tester, 1), 'turn broke off: permission denied');
        expect(wordsOf(tester, 2), 'Claude Code cut the turn');
        expect(wordsOf(tester, 3), '★ continue  \n  try again');
      });

      testWidgets('a click on a way sends it, with Command into the prompt, '
          'as the agent\'s ways are pressed', (tester) async {
        final taken = <(String, bool)>[];
        void take(String text, {required bool send, Object? list}) =>
            taken.add((text, send));
        chosenWays.offer(session.id, take);
        addTearDown(() => chosenWays.withdraw(session.id, take));
        // The session's draft of the same words makes no draft of the
        // window's way: it is sent all the same.
        await show(
          tester,
          said: [
            entry(ConversationEntryKind.prompt, 'собери', 0),
            entry(ConversationEntryKind.failure, 'API Error: Overloaded.', 1),
          ],
          of: AgentSession.fromJson({
            ...agentSessionJson(state: 'idleInferred'),
            'conversation': {'key': 'claude:abc', 'length': 60},
            'summary': {
              'now': 'жду',
              'suggestions': ['продолжи', 'повтори'],
              'drafts': ['продолжи', 'повтори'],
              'at': '2026-11-13T06:40:00.000Z',
            },
          }),
        );
        expect(wordsOf(tester, 2), ways, reason: 'no pencil');

        await tester.tapAt(wayAt(tester, 2, 0), kind: PointerDeviceKind.mouse);
        expect(taken, [('продолжи', true)]);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.tapAt(wayAt(tester, 2, 1), kind: PointerDeviceKind.mouse);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        expect(taken.last, ('повтори\n', false));
      });

      testWidgets('the owner\'s prompt after them spends them: they stay, '
          'quiet, and take a click with Command alone', (tester) async {
        final taken = <(String, bool)>[];
        void take(String text, {required bool send, Object? list}) =>
            taken.add((text, send));
        chosenWays.offer(session.id, take);
        addTearDown(() => chosenWays.withdraw(session.id, take));
        await show(
          tester,
          said: [
            entry(ConversationEntryKind.prompt, 'собери', 0),
            entry(ConversationEntryKind.failure, 'API Error: Overloaded.', 1),
            entry(ConversationEntryKind.prompt, 'продолжи', 2),
            entry(ConversationEntryKind.answer, 'собрал', 3),
          ],
        );
        expect(frames(tester).map((frame) => frame.mark), [
          '❯',
          '∷',
          '›',
          '❯',
          '⏺',
        ]);
        expect(wordsOf(tester, 2), ways);
        expect(frames(tester)[2].ink & MdInk.quiet, isNot(0));
        await tester.tapAt(wayAt(tester, 2, 1), kind: PointerDeviceKind.mouse);
        expect(taken, isEmpty);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.tapAt(wayAt(tester, 2, 1), kind: PointerDeviceKind.mouse);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        expect(taken, [('повтори\n', false)]);
      });

      testWidgets('the agent\'s own ways after the error stand alone, and an '
          'error the agent went on after, or none, gives none', (tester) async {
        await show(
          tester,
          said: [
            entry(ConversationEntryKind.prompt, 'собери', 0),
            // Gone on after: the turn did not end on it.
            entry(ConversationEntryKind.failure, 'API Error: Timeout.', 1),
            entry(ConversationEntryKind.answer, 'собрал', 2),
            entry(ConversationEntryKind.prompt, 'проверь', 3),
            // The agent's ways after the error, past its step.
            entry(ConversationEntryKind.failure, 'API Error: Overloaded.', 4),
            entry(ConversationEntryKind.now, 'жду', 5),
            entry(ConversationEntryKind.suggestions, 'почини\nоткати', 6),
            entry(ConversationEntryKind.prompt, 'почини', 7),
            // Ended on it: the window's.
            entry(ConversationEntryKind.failure, 'API Error: Overloaded.', 8),
          ],
        );
        expect(frames(tester).map((frame) => frame.mark), [
          '❯',
          '∷',
          '⏺',
          '❯',
          '∷',
          '◇',
          '›',
          '❯',
          '∷',
          '›',
        ]);
        expect(wordsOf(tester, 6), 'почини  \nоткати');
        expect(wordsOf(tester, 9), ways);

        // No error, no ways.
        await tester.pumpWidget(const SizedBox());
        await show(tester, said: mixed);
        expect(frames(tester), hasLength(mixed.length));
        expect(text(tester), isNot(contains('продолжи')));
      });

      // Where an entry starts in the whole page counts the ways' signs
      // before it, the window's and the session's: a click on a prompt
      // after them opened the whole page short of it.
      testWidgets('a click on a filtered entry after them tells where it '
          'starts in the whole page', (tester) async {
        final said = [
          entry(ConversationEntryKind.prompt, 'собери', 0),
          entry(ConversationEntryKind.answer, 'готово', 1),
          entry(ConversationEntryKind.suggestions, 'да, собери\nпочини', 2),
          entry(ConversationEntryKind.prompt, 'да, собери', 3),
          entry(ConversationEntryKind.failure, 'API Error: Overloaded.', 4),
          entry(ConversationEntryKind.prompt, 'продолжи', 5),
        ];
        final starred = AgentSession.fromJson({
          ...agentSessionJson(state: 'idleInferred'),
          'conversation': {'key': 'claude:abc', 'length': 60},
          'summary': {
            'now': 'жду',
            'suggestions': ['да, собери', 'почини'],
            'recommended': ['да, собери'],
            'at': '2026-11-13T06:40:00.000Z',
          },
        });
        await show(tester, said: said, of: starred);
        expect(frames(tester), hasLength(said.length + 1));
        final start = frames(tester).last.start;
        expect(text(tester).substring(start), 'продолжи');

        final told = <MdRange>[];
        await tester.pumpWidget(const SizedBox());
        await show(
          tester,
          said: said,
          of: starred,
          filter: HistoryFilter.prompts,
          onWhole: told.add,
        );
        // A short page rests on the bottom: its last line is the last
        // prompt's.
        final grid = tester.getRect(find.byType(MdGridView));
        await tester.tapAt(
          Offset(grid.center.dx, grid.bottom - 2),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        expect(told.map((entry) => entry.start), [start]);
      });

      /// The inks of the ways at [frame] of the page, a way each, as they
      /// are written: lit, quiet once chosen, none once spent.
      List<int> inksOf(WidgetTester tester, int frame) => [
        for (final span in [
          ...frames(tester)[frame].spans,
        ]..sort((a, b) => a.start.compareTo(b.start)))
          span.ink,
      ];
      const fresh = MdInk.said | MdInk.quiet;

      // The review of task 208, finding 1: both lists were keyed as the
      // session's latest, the same for each, and «продолжи» chosen under
      // one error stood chosen under the next.
      testWidgets('a way chosen under one error goes quiet there, the same '
          'way under the next one fresh and starred', (tester) async {
        final ofItsOwn = AgentSession.fromJson({
          ...agentSessionJson(id: 'session-208', state: 'idleInferred'),
          'conversation': {'key': 'claude:task-208', 'length': 4},
        });
        final typed = <String>[];
        bool type(
          String text, {
          required List<String> images,
          required void Function() onDropped,
          void Function()? onTakenBack,
          int? turn,
        }) {
          typed.add(text);
          return true;
        }

        TakePrompt bind() => type;
        chosenWays.offerPrompt(ofItsOwn.id, bind);
        addTearDown(() => chosenWays.withdrawPrompt(ofItsOwn.id, bind));
        final keys = FocusNode();
        addTearDown(keys.dispose);
        final first = [
          entry(ConversationEntryKind.prompt, 'собери', 0),
          entry(ConversationEntryKind.failure, 'API Error: Overloaded.', 1),
        ];
        await show(tester, said: first, of: ofItsOwn, prompt: keys);
        expect(inksOf(tester, 2), [fresh, fresh]);
        await tester.tapAt(wayAt(tester, 2, 0), kind: PointerDeviceKind.mouse);
        await tester.pump(heldSendDelay);
        expect(typed, ['продолжи'], reason: 'sent through the prompt');
        expect(inksOf(tester, 2), [MdInk.quiet, fresh], reason: 'chosen');
        expect(
          chosenWays.of(ofItsOwn.id),
          isEmpty,
          reason: "none of the session's own list",
        );

        // The prompt came, and the turn ended on another error.
        await tester.pumpWidget(const SizedBox());
        await show(
          tester,
          said: [
            ...first,
            entry(ConversationEntryKind.prompt, 'продолжи', 2),
            entry(ConversationEntryKind.failure, 'API Error: Overloaded.', 3),
          ],
          of: ofItsOwn,
          prompt: keys,
        );
        expect(frames(tester).map((frame) => frame.mark), [
          '❯',
          '∷',
          '›',
          '❯',
          '∷',
          '›',
        ]);
        expect(frames(tester)[2].ink & MdInk.quiet, isNot(0), reason: 'spent');
        expect(wordsOf(tester, 5), ways, reason: 'starred');
        expect(frames(tester)[5].ink & MdInk.quiet, 0);
        expect(inksOf(tester, 5), [fresh, fresh], reason: 'none chosen');
      });

      // The review of task 208: a way of a list of the session's spent long
      // since, chosen with Command, was chosen of its latest list, and the
      // same words there went quiet.
      testWidgets("a way of the session's spent list chosen with Command "
          'leaves its latest list fresh; one of the latest is chosen as the '
          'field under the console chooses it', (tester) async {
        final listed = AgentSession.fromJson({
          ...agentSessionJson(id: 'session-208-lists', state: 'idleInferred'),
          'conversation': {'key': 'claude:task-208-lists', 'length': 6},
          'summary': {
            'now': 'жду',
            'suggestions': ['да, собери', 'проверь'],
            'at': '2026-11-16T10:04:00.000Z',
            'suggestions_at': '2026-11-16T10:04:00.000Z',
          },
        });
        final latest = listed.summary!.suggestionsAt;
        final keys = FocusNode();
        addTearDown(keys.dispose);
        await show(
          tester,
          said: [
            entry(ConversationEntryKind.prompt, 'собери', 0),
            entry(ConversationEntryKind.answer, 'собрал', 1),
            entry(ConversationEntryKind.suggestions, 'да, собери\nпочини', 1),
            entry(ConversationEntryKind.prompt, 'почини', 2),
            entry(ConversationEntryKind.answer, 'починил', 5),
            entry(ConversationEntryKind.suggestions, 'да, собери\nпроверь', 5),
          ],
          of: listed,
          prompt: keys,
          // The prompt between its rules (task 209): the spent list in sight.
          height: 360,
        );
        expect(frames(tester).map((frame) => frame.mark), [
          '❯',
          '⏺',
          '›',
          '❯',
          '⏺',
          '›',
        ]);
        expect(frames(tester)[2].ink & MdInk.quiet, isNot(0), reason: 'spent');
        expect(inksOf(tester, 5), [fresh, fresh]);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.tapAt(wayAt(tester, 2, 0), kind: PointerDeviceKind.mouse);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pump();
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          'да, собери',
          reason: 'into the prompt',
        );
        expect(inksOf(tester, 5), [fresh, fresh], reason: 'still fresh');
        expect(chosenWays.of(listed.id, list: latest), isEmpty);

        // A way of the latest list: chosen of the list the field shows.
        await tester.tapAt(wayAt(tester, 5, 1), kind: PointerDeviceKind.mouse);
        await tester.pump();
        expect(inksOf(tester, 5), [fresh, MdInk.quiet]);
        expect(chosenWays.of(listed.id, list: latest), {'проверь'});
      });

      // The review of task 208, round 2, finding 1: a list of the turn
      // before in the latest's words was taken for the latest, past the
      // owner's prompt between them.
      testWidgets("a way of the turn before's list in the latest's words, "
          'chosen with Command, leaves the latest fresh', (tester) async {
        final listed = AgentSession.fromJson({
          ...agentSessionJson(id: 'session-208-again', state: 'idleInferred'),
          'conversation': {'key': 'claude:task-208-again', 'length': 6},
          'summary': {
            'now': 'жду',
            'suggestions': ['да, собери', 'проверь'],
            'at': '2026-11-16T10:04:00.000Z',
            'suggestions_at': '2026-11-16T10:04:00.000Z',
          },
        });
        final latest = listed.summary!.suggestionsAt;
        final keys = FocusNode();
        addTearDown(keys.dispose);
        await show(
          tester,
          said: [
            entry(ConversationEntryKind.prompt, 'собери', 0),
            entry(ConversationEntryKind.answer, 'собрал', 1),
            entry(ConversationEntryKind.suggestions, 'да, собери\nпроверь', 1),
            entry(ConversationEntryKind.prompt, 'проверь', 2),
            entry(ConversationEntryKind.answer, 'проверил', 5),
            entry(ConversationEntryKind.suggestions, 'да, собери\nпроверь', 5),
          ],
          of: listed,
          prompt: keys,
          // The prompt between its rules (task 209): the spent list in sight.
          height: 360,
        );
        expect(frames(tester)[2].ink & MdInk.quiet, isNot(0), reason: 'spent');
        expect(inksOf(tester, 5), [fresh, fresh]);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.tapAt(wayAt(tester, 2, 0), kind: PointerDeviceKind.mouse);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pump();
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          'да, собери',
          reason: 'into the prompt',
        );
        expect(inksOf(tester, 5), [fresh, fresh], reason: 'still fresh');
        expect(chosenWays.of(listed.id, list: latest), isEmpty);

        // The same way of the latest list: chosen of it.
        await tester.tapAt(wayAt(tester, 5, 0), kind: PointerDeviceKind.mouse);
        await tester.pump();
        expect(inksOf(tester, 5), [MdInk.quiet, fresh]);
        expect(chosenWays.of(listed.id, list: latest), {'да, собери'});
      });

      // The review of task 208, round 3: a turn the scheduler fired has no
      // prompt in the conversation, and the list before it, in the latest's
      // words, was taken for the latest all the same.
      testWidgets("a way of a list before a scheduler's turn in the latest's "
          'words, chosen with Command, leaves the latest fresh', (
        tester,
      ) async {
        final listed = AgentSession.fromJson({
          ...agentSessionJson(id: 'session-208-fired', state: 'idleInferred'),
          'conversation': {'key': 'claude:task-208-fired', 'length': 5},
          'summary': {
            'now': 'жду',
            'suggestions': ['да, собери', 'проверь'],
            'at': '2026-11-16T10:04:00.000Z',
            'suggestions_at': '2026-11-16T10:04:00.000Z',
          },
        });
        final latest = listed.summary!.suggestionsAt;
        final keys = FocusNode();
        addTearDown(keys.dispose);
        await show(
          tester,
          said: [
            entry(ConversationEntryKind.prompt, 'собери', 0),
            entry(ConversationEntryKind.answer, 'собрал', 1),
            entry(ConversationEntryKind.suggestions, 'да, собери\nпроверь', 1),
            entry(ConversationEntryKind.answer, 'проверил по расписанию', 5),
            entry(ConversationEntryKind.suggestions, 'да, собери\nпроверь', 5),
          ],
          of: listed,
          prompt: keys,
          height: 600,
        );
        expect(inksOf(tester, 4), [fresh, fresh]);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.tapAt(wayAt(tester, 2, 0), kind: PointerDeviceKind.mouse);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pump();
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          'да, собери',
          reason: 'into the prompt',
        );
        expect(inksOf(tester, 4), [fresh, fresh], reason: 'still fresh');
        expect(chosenWays.of(listed.id, list: latest), isEmpty);
      });

      // The review of task 208, round 2, finding 2: ways of four spent
      // lists, chosen with Command after «продолжи», pushed its choice out
      // of the lists kept, and it stood fresh again under the error.
      testWidgets('ways of spent lists chosen with Command leave the way '
          'chosen under the error chosen', (tester) async {
        final ofItsOwn = AgentSession.fromJson({
          ...agentSessionJson(id: 'session-208-kept', state: 'idleInferred'),
          'conversation': {'key': 'claude:task-208-kept', 'length': 10},
        });
        final keys = FocusNode();
        addTearDown(keys.dispose);
        await show(
          tester,
          said: [
            entry(ConversationEntryKind.suggestions, 'первый путь\nещё', 0),
            entry(ConversationEntryKind.prompt, 'первый путь', 1),
            entry(ConversationEntryKind.suggestions, 'второй путь\nещё', 2),
            entry(ConversationEntryKind.prompt, 'второй путь', 3),
            entry(ConversationEntryKind.suggestions, 'третий путь\nещё', 4),
            entry(ConversationEntryKind.prompt, 'третий путь', 5),
            entry(ConversationEntryKind.suggestions, 'четвёртый путь\nещё', 6),
            entry(ConversationEntryKind.prompt, 'четвёртый путь', 7),
            entry(ConversationEntryKind.failure, 'API Error: Overloaded.', 8),
          ],
          of: ofItsOwn,
          prompt: keys,
          height: 600,
        );
        expect(frames(tester).map((frame) => frame.mark), [
          '›',
          '❯',
          '›',
          '❯',
          '›',
          '❯',
          '›',
          '❯',
          '∷',
          '›',
        ]);
        expect(inksOf(tester, 9), [fresh, fresh]);

        Future<void> chooseWithCommand(int frame) async {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
          await tester.tapAt(
            wayAt(tester, frame, 0),
            kind: PointerDeviceKind.mouse,
          );
          await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
          await tester.pump();
        }

        await chooseWithCommand(9);
        expect(inksOf(tester, 9), [MdInk.quiet, fresh], reason: 'chosen');
        for (final frame in [0, 2, 4, 6]) {
          await chooseWithCommand(frame);
        }
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          'продолжи\nпервый путь\nвторой путь\nтретий путь\n'
          'четвёртый путь',
          reason: 'into the prompt, each',
        );
        expect(inksOf(tester, 9), [MdInk.quiet, fresh], reason: 'still chosen');
      });

      // The review of task 208, finding 2: the turn's bounds after an
      // error, the next error and the owner's prompt.
      testWidgets('of errors one after another the last alone has them', (
        tester,
      ) async {
        await show(
          tester,
          said: [
            entry(ConversationEntryKind.prompt, 'собери', 0),
            entry(ConversationEntryKind.failure, 'API Error: Timeout.', 1),
            entry(ConversationEntryKind.failure, 'API Error: Overloaded.', 2),
          ],
        );
        expect(frames(tester).map((frame) => frame.mark), ['❯', '∷', '∷', '›']);
        expect(wordsOf(tester, 3), ways);
      });

      testWidgets("the owner's prompt with no answer yet spends them", (
        tester,
      ) async {
        await show(
          tester,
          said: [
            entry(ConversationEntryKind.prompt, 'собери', 0),
            entry(ConversationEntryKind.failure, 'API Error: Overloaded.', 1),
            entry(ConversationEntryKind.prompt, 'продолжи', 2),
          ],
        );
        expect(frames(tester).map((frame) => frame.mark), ['❯', '∷', '›', '❯']);
        expect(wordsOf(tester, 2), ways);
        expect(frames(tester)[2].ink & MdInk.quiet, isNot(0));
        expect(inksOf(tester, 2), isEmpty, reason: 'none lit');
      });

      // The review of task 208, finding 3.
      testWidgets('in English they are «continue» and «try again»', (
        tester,
      ) async {
        await show(
          tester,
          said: [
            entry(ConversationEntryKind.prompt, 'build it', 0),
            entry(ConversationEntryKind.failure, 'API Error: Overloaded.', 1),
          ],
          locale: const Locale('en'),
        );
        // Under the starred one's words: two no-break spaces in.
        expect(wordsOf(tester, 2), '★ continue  \n  try again');
      });

      testWidgets("an error the agent went on after with a picker's "
          'question, answered, gives none', (tester) async {
        await show(
          tester,
          said: [
            entry(ConversationEntryKind.prompt, 'собери', 0),
            entry(ConversationEntryKind.failure, 'API Error: Overloaded.', 1),
            entry(
              ConversationEntryKind.question,
              '**Имя**\nКак назвать блок?\n- Копия — слово\n- Worktree',
              2,
            ),
            entry(ConversationEntryKind.prompt, '\u001CИмя →\u001D Копия', 2),
          ],
        );
        expect(frames(tester).map((frame) => frame.mark), isNot(contains('›')));
        expect(text(tester), isNot(contains('продолжи')));
      });

      // The owner's word on the proposal of task 208 (2026-12-08):
      // «продолжи» and «повтори» «и в поле под консолью», by the page's
      // rule.
      test('the field under the console is given the ways the page ends '
          'with, and none once anything but a task or a step follows', () {
        WindowWays? last(List<ConversationEntry> said) => windowWaysLast(
          said,
          ways: ['продолжи', 'повтори'],
          recommended: ['продолжи'],
        );
        final failed = [
          entry(ConversationEntryKind.prompt, 'собери', 0),
          entry(ConversationEntryKind.failure, 'API Error: Overloaded.', 1),
        ];
        final given = last(failed)!;
        expect(given.at, failed[1].at, reason: "their list is the error's");
        expect(given.ways, ['продолжи', 'повтори']);
        expect(given.recommended, ['продолжи']);
        expect(
          last([
            ...failed,
            entry(ConversationEntryKind.task, 'сборка', 2),
            entry(ConversationEntryKind.now, 'собираю', 3),
          ])?.at,
          failed[1].at,
        );
        final again = entry(ConversationEntryKind.failure, 'API Error', 2);
        expect(last([...failed, again])?.at, again.at, reason: 'the last');
        // A turn Claude Code cut gives them as an error does (task 344).
        final cut = entry(ConversationEntryKind.cut, 'interrupt.other', 2);
        expect(last([...failed, cut])?.ways, ['продолжи', 'повтори']);
        expect(last([...failed, cut])?.at, cut.at);

        // A command by itself leaves them (task 495), its answer does not.
        final command = entry(ConversationEntryKind.prompt, '/rename имя', 2);
        expect(last([...failed, command])?.at, failed[1].at);
        expect(
          last([
            ...failed,
            command,
            entry(ConversationEntryKind.answer, 'готово', 3),
          ]),
          isNull,
        );
        for (final (kind, text) in [
          (ConversationEntryKind.prompt, 'продолжи'),
          (ConversationEntryKind.suggestions, 'проверь'),
          (ConversationEntryKind.answer, 'собрал'),
          (ConversationEntryKind.question, 'Собрать?'),
        ]) {
          expect(
            last([...failed, entry(kind, text, 2)]),
            isNull,
            reason: '$kind',
          );
        }
        expect(
          last([
            ...failed,
            entry(ConversationEntryKind.prompt, 'продолжи', 2),
            entry(ConversationEntryKind.answer, 'собрал', 3),
          ]),
          isNull,
          reason: 'spent with its turn',
        );
        expect(last(failed.take(1).toList()), isNull, reason: 'no error');
      });

      // The review of task 208, round 4. The session's latest list given
      // after the error, and before the owner's next prompt, stands in the
      // window's place: the helper writes a list into the conversation with
      // an answer alone (finding 4); to the millisecond, a list of the
      // error's own moment being of the turn it ended (finding 3). A prompt
      // the window sent after the error takes them, the agent at work
      // spends them (finding 2).
      test("the session's latest list given after the error stands in the "
          "window's place, a prompt sent after it takes them, the agent at "
          'work spends them', () {
        const ways = ['продолжи', 'повтори'];
        const recommended = ['продолжи'];
        WindowWays? last(
          List<ConversationEntry> said, {
          LatestWays? latest,
          List<ConversationEntry> sent = const [],
          bool working = false,
        }) => windowWaysLast(
          said,
          ways: ways,
          recommended: recommended,
          latest: latest,
          sent: sent,
          working: working,
        );
        List<String> given(List<ConversationEntry> said, LatestWays latest) => [
          for (final each in failureWaysIn(
            said,
            ways: ways,
            recommended: recommended,
            latest: latest,
          ).entries)
            if (each.kind == ConversationEntryKind.suggestions) each.text,
        ];
        LatestWays latestAt(DateTime at) => (at: at, ways: ['проверь']);
        const milli = Duration(milliseconds: 1);
        final failed = [
          entry(ConversationEntryKind.prompt, 'собери', 0),
          entry(ConversationEntryKind.failure, 'API Error: Overloaded.', 1),
        ];
        final error = failed[1].at;

        expect(last(failed, latest: latestAt(error.add(milli))), isNull);
        expect(given(failed, latestAt(error.add(milli))), ['проверь']);
        expect(
          last(failed, latest: latestAt(error))?.at,
          error,
          reason: "of the error's moment: the turn it ended",
        );
        expect(
          last(failed, latest: latestAt(error.subtract(milli)))?.at,
          error,
        );

        // An error the owner's prompt came after has the session's list
        // given between them; the window's when it came after the prompt.
        final prompted = [
          ...failed,
          entry(ConversationEntryKind.prompt, 'собери ещё', 3),
          entry(ConversationEntryKind.failure, 'API Error', 4),
        ];
        expect(given(prompted, latestAt(DateTime.utc(2026, 11, 16, 10, 2))), [
          'проверь',
          'продолжи\nповтори',
        ]);
        expect(given(prompted, latestAt(prompted[2].at)), [
          'продолжи\nповтори',
          'продолжи\nповтори',
        ], reason: "of the prompt's moment: its turn's");
        expect(given(prompted, latestAt(prompted[3].at.add(milli))), [
          'продолжи\nповтори',
          'проверь',
        ]);

        ConversationEntry sentAt(DateTime at) => ConversationEntry(
          kind: ConversationEntryKind.prompt,
          text: 'продолжи',
          at: at,
        );
        expect(
          last(failed, sent: [sentAt(error.add(const Duration(seconds: 5)))]),
          isNull,
        );
        expect(
          last(
            failed,
            sent: [sentAt(error.subtract(const Duration(seconds: 5)))],
          )?.spent,
          isFalse,
          reason: 'sent before the error: the helper brings it after',
        );
        expect(last(failed)?.spent, isFalse);
        expect(last(failed, working: true)?.spent, isTrue);
      });
    });

    testWidgets('prompts with no answer between them are one block', (
      tester,
    ) async {
      // «в фильтре промптов соединяй промпты, идущие друг за другом», «я
      // имел в виду промпты, между которыми нет ответов агента» (the owner,
      // 2026-11-16).
      final said = [
        entry(ConversationEntryKind.prompt, 'промпт один', 0),
        entry(ConversationEntryKind.prompt, 'промпт два', 1),
        entry(ConversationEntryKind.task, 'задача', 2),
        entry(ConversationEntryKind.prompt, 'промпт три', 3),
        entry(ConversationEntryKind.answer, 'ответ', 4),
        entry(ConversationEntryKind.prompt, 'промпт четыре', 5),
      ];
      await show(tester, said: said, filter: HistoryFilter.prompts);
      final layout = mdGridUnder(tester, find.byType(MdGridView)).mdLayout!;
      final page = conversationPage([
        for (final each in said)
          if (each.kind == ConversationEntryKind.prompt) each,
      ], time: (_) => '');
      int line(int index) => layout.lineOfNodeAt(page.frames[index].start);
      expect(line(1) - line(0), 1, reason: 'one after another');
      expect(line(2) - line(1), 1, reason: 'a task between is no answer');
      expect(line(3) - line(2), 2, reason: 'answered between: apart');
      // On the summary's ground, one ground for the prompts that stand
      // together, a plain line between those apart: «промптам добавь фон
      // как у сводки» (the owner, 2026-11-29).
      for (var at = line(0); at <= line(3); at++) {
        expect(
          layout.line(at).ground,
          at == line(3) - 1 ? MdGround.none : MdGround.said,
          reason: 'line $at',
        );
      }

      // On the whole page a prompt after a task stands apart, as ever.
      await show(tester, said: said);
      final whole = conversationPage(said, time: (_) => '');
      final all = mdGridUnder(tester, find.byType(MdGridView)).mdLayout!;
      int wholeLine(int index) => all.lineOfNodeAt(whole.frames[index].start);
      expect(wholeLine(1) - wholeLine(0), 1);
      expect(wholeLine(3) - wholeLine(2), 2);
    });

    // «нужно вопросы перенести и в фильтр промптов. без вопросов ответы
    // непонятны. но тут без вариантов ответов. только название, вопрос
    // и мой ответ» (the owner's task 75, 2026-12-03).
    testWidgets('the prompts show a picker\'s question without its ways, its '
        'answer right under it', (tester) async {
      final said = [
        entry(ConversationEntryKind.prompt, 'промпт один', 0),
        entry(
          ConversationEntryKind.question,
          '**Имя**\nКак назвать блок?\n- Копия — слово\n- Worktree',
          1,
        ),
        entry(ConversationEntryKind.prompt, '\u001CИмя →\u001D Копия', 1),
      ];
      await show(tester, said: said, filter: HistoryFilter.prompts);
      expect(text(tester), contains('Как назвать блок?'));
      expect(text(tester), isNot(contains('Worktree')));
      expect(text(tester), isNot(contains('Имя →')));
      final layout = mdGridUnder(tester, find.byType(MdGridView)).mdLayout!;
      final page = conversationPage(
        pickerAnswersInPlace(said),
        time: (_) => '',
        ways: false,
      );
      int line(int index) => layout.lineOfNodeAt(page.frames[index].start);
      expect(line(1) - line(0), 2, reason: 'asked: apart');
      expect(
        line(2) - line(1),
        2,
        reason: 'its name and itself, then the answer',
      );

      // The whole conversation keeps the ways.
      await tester.pumpWidget(const SizedBox());
      await show(tester, said: said);
      expect(text(tester), contains('- Worktree'));
      expect(text(tester), isNot(contains('Имя →')));
    });

    testWidgets('the entry under the pointer is lit up, to say it is pressed', (
      tester,
    ) async {
      // «в фильтрах выделяй строку при ведении мышью. чтобы было видно, что
      // на неё можно нажать» (the owner, 2026-11-16).
      await show(
        tester,
        said: mixed,
        filter: HistoryFilter.tasks,
        onWhole: (_) {},
      );
      final lit = find.byKey(const ValueKey('conversation-lit'));
      expect(lit, isNot(paints..rect()));
      final grid = tester.getRect(find.byType(MdGridView));
      final view = tester.state<MdGridViewState>(find.byType(MdGridView));
      final page = conversationPage([mixed[1], mixed[3]], time: (_) => '');
      final step = view.linesBetween(page.frames[1].start, null)!;
      final cell = mdGridUnder(tester, find.byType(MdGridView)).cellSize;
      expect(step.bottom - step.top, cell.height, reason: 'one line');
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(
        Offset(grid.center.dx, grid.top + step.top + cell.height / 2),
      );
      await tester.pump();
      expect(
        lit,
        paints..rect(rect: Rect.fromLTRB(0, step.top, grid.width, step.bottom)),
      );
      await mouse.moveTo(Offset.zero);
      await tester.pump();
      expect(lit, isNot(paints..rect()));

      // The whole conversation lights nothing: a press there opens nothing.
      await show(tester, said: mixed, onWhole: (_) {});
      expect(lit, findsNothing);
    });

    testWidgets('a filter that leaves nothing says so', (tester) async {
      await show(
        tester,
        said: [mixed.first, mixed[2]],
        filter: HistoryFilter.tasks,
      );
      expect(find.byType(MdGridView), findsNothing);
      expect(find.text('Таких записей пока нет'), findsOneWidget);
    });

    testWidgets('a click on an entry tells where it starts in the whole '
        'conversation', (tester) async {
      final told = <MdRange>[];
      await show(
        tester,
        said: mixed,
        filter: HistoryFilter.tasks,
        onWhole: told.add,
      );
      // A short page rests on the bottom: its last line is the step's.
      final grid = tester.getRect(find.byType(MdGridView));
      final whole = conversationPage(mixed, time: (_) => '');
      await tester.tapAt(
        Offset(grid.center.dx, grid.bottom - 2),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      expect(told.map((entry) => entry.start), [whole.frames[3].start]);
      await tester.tapAt(
        Offset(grid.center.dx, grid.top + 2),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      expect(told.map((entry) => entry.start), [
        whole.frames[3].start,
        whole.frames[1].start,
      ]);
    });

    testWidgets('a drag chooses words and tells nothing; the whole '
        'conversation takes no clicks', (tester) async {
      final told = <MdRange>[];
      await show(
        tester,
        said: mixed,
        filter: HistoryFilter.tasks,
        onWhole: told.add,
      );
      final grid = tester.getRect(find.byType(MdGridView));
      final drag = await tester.startGesture(
        Offset(grid.left + 40, grid.bottom - 2),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(60, 0));
      await drag.up();
      await tester.pump();
      expect(told, isEmpty);

      await show(tester, said: mixed, onWhole: told.add);
      await tester.tapAt(
        tester.getRect(find.byType(MdGridView)).center,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      expect(told, isEmpty);
    });

    testWidgets('a double click chooses a word and opens nothing; a click '
        'opens once the Mac\'s wait of a double click is out', (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel(NativeControl.channelName),
        (call) async => call.method == 'doubleClickInterval' ? 0.3 : null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel(NativeControl.channelName),
          null,
        ),
      );
      final told = <MdRange>[];
      await show(
        tester,
        said: mixed,
        filter: HistoryFilter.tasks,
        onWhole: told.add,
      );
      final at =
          tester.getRect(find.byType(MdGridView)).bottomLeft +
          const Offset(40, -2);
      await tester.tapAt(at, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tapAt(at, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(seconds: 1));
      expect(told, isEmpty);

      await tester.tapAt(at, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 200));
      expect(told, isEmpty, reason: 'a second click may still come');
      await tester.pump(const Duration(milliseconds: 200));
      expect(told, hasLength(1));
    });
  });

  group('the page', () {
    const task = ConversationEntryKind.task;
    const now = ConversationEntryKind.now;
    const prompt = ConversationEntryKind.prompt;
    const answer = ConversationEntryKind.answer;
    List<ConversationEntry> answers(String of, int hour) => [
      for (var i = 0; i < 40; i++)
        ConversationEntry(
          kind: answer,
          text: '$of $i',
          at: DateTime.utc(2026, 11, 12, hour, 3 + i),
        ),
    ];
    // 0 the prompt, 1 a task, 2 its step, 3–42 their answers; 43 the next
    // prompt, 44 its task, 45 its step, 46–85 theirs.
    final two = [
      ConversationEntry(
        kind: prompt,
        text: 'почини панель',
        at: DateTime.utc(2026, 11, 12, 9),
      ),
      ConversationEntry(
        kind: task,
        text: 'Чиню панель',
        at: DateTime.utc(2026, 11, 12, 10),
      ),
      ConversationEntry(
        kind: now,
        text: 'читаю тесты',
        at: DateTime.utc(2026, 11, 12, 10, 1),
      ),
      ...answers('панель', 10),
      ConversationEntry(
        kind: prompt,
        text: 'почини окно',
        at: DateTime.utc(2026, 11, 12, 10, 59),
      ),
      ConversationEntry(
        kind: task,
        text: 'Чиню окно',
        at: DateTime.utc(2026, 11, 12, 11),
      ),
      ConversationEntry(
        kind: now,
        text: 'читаю окно',
        at: DateTime.utc(2026, 11, 12, 11, 1),
      ),
      ...answers('окно', 11),
    ];

    // «Задачи и Сейчас без фона - цвет букв из палитры для задач» (the
    // owner, 2026-11-27); the step in its own: «не пойму, почему Задача
    // и Сейчас одного цвета» (2026-11-27).
    // The prompt on the summary's ground: «промптам добавь фон как
    // у сводки» (the owner, 2026-11-29), where the ways to go on, in its
    // colour, were taken for prompts.
    test('the page draws the prompt on its ground in its ink, the task and '
        'its step on none in the tasks\' ink, the step\'s its own, an answer '
        'on none', () {
      final page = conversationPage(two, time: (_) => '');
      expect(
        [
          for (final frame in page.frames)
            (frame.mark, frame.ground, frame.ink),
        ],
        containsAllInOrder([
          ('❯', MdGround.said, MdInk.said),
          ('◆', MdGround.none, MdInk.accent),
          ('◇', MdGround.none, MdInk.accent | MdInk.step),
        ]),
      );
      expect(
        page.frames.where((frame) => frame.mark == '⏺').map((f) => f.ground),
        everyElement(MdGround.none),
      );
    });

    // «мне было бы интересно увидеть саму ошибку в Беседе» (the owner's
    // task 130, 2026-12-06), behind Claude Code's own sign for it: «вот
    // этот знак ∷ claude ставит перед ошибкой вместо нашей большой средней
    // точки ⏺️» (the owner's task 196, 2026-12-08).
    test('the error that ended a turn stands as Claude Code wrote it, behind '
        'its ∷ a column wide, all in the failure\'s ink, and only the whole '
        'conversation shows it', () {
      const error = 'API Error: Connection lost mid-response.';
      final page = conversationPage([
        ConversationEntry(
          kind: ConversationEntryKind.failure,
          text: error,
          at: DateTime.utc(2026, 12, 6, 14),
        ),
      ], time: (_) => '');
      expect(page.text, error);
      final frame = page.frames.single;
      expect(
        (frame.mark, frame.ink, frame.markInk),
        ('∷', MdInk.failure, MdInk.failure),
      );
      final line = MdLayout(
        MdDoc.parse(page.text, frames: page.frames),
        look: MdLook.text,
        columns: 100,
      ).line(0);
      expect(line.text, startsWith('∷'));
      expect(line.columns[line.text.indexOf('API')], MdFrame.lead);
      expect(HistoryFilter.all.shows(ConversationEntryKind.failure), isTrue);
      expect(HistoryFilter.tasks.shows(ConversationEntryKind.failure), isFalse);
      expect(
        HistoryFilter.prompts.shows(ConversationEntryKind.failure),
        isFalse,
      );
    });

    // Both found by the codex review of task 130 (2026-12-06).
    test('the error is red whole, its link too, and a fence it left open '
        'takes nothing after it', () {
      MdLayout laid(List<ConversationEntry> entries) {
        final page = conversationPage(entries, time: (_) => '');
        return MdLayout(
          MdDoc.parse(page.text, frames: page.frames),
          look: MdLook.text,
          columns: 100,
        );
      }

      ConversationEntry said(ConversationEntryKind kind, String text) =>
          ConversationEntry(
            kind: kind,
            text: text,
            at: DateTime.utc(2026, 12, 6),
          );
      final linked = laid([
        said(
          ConversationEntryKind.failure,
          'API Error: see https://example.org/billing',
        ),
      ]).line(0);
      final glyphs = MdGlyphs(
        MdPaint(Brightness.dark, claudeLinks: true),
        TextScaler.noScaling,
      );
      addTearDown(glyphs.dispose);
      for (final word in ['API', 'https']) {
        expect(
          glyphs.styleOf(linked.inks[linked.text.indexOf(word)]).color,
          glyphs.paint.failure,
          reason: word,
        );
      }
      final open = laid([
        said(
          ConversationEntryKind.failure,
          'API Error: invalid input\n```\npartial',
        ),
        said(ConversationEntryKind.prompt, 'continue'),
      ]);
      final prompt = [for (var i = 0; i < open.lineCount; i++) open.line(i)]
          .firstWhere((line) => line.text.contains('continue'));
      expect(prompt.ground, MdGround.said);
    });

    test('a picker answer stands on the page a line a question, its '
        'questions in the questions\' ink', () {
      final page = conversationPage([
        ConversationEntry(
          kind: prompt,
          text: '\u001CФрукт →\u001D Яблоко; \u001CЦвет →\u001D Зелёный',
          at: DateTime.utc(2026, 11, 12, 9),
        ),
      ], time: (_) => '');
      // «краткий вопрос: ответ» (the owner's task 209, 2026-12-08).
      expect(page.text, 'Фрукт: Яблоко  \nЦвет: Зелёный');
      expect(
        [
          for (final span in page.frames.single.spans)
            (page.text.substring(span.start, span.end), span.ink),
        ],
        [('Фрукт:', MdInk.question), ('Цвет:', MdInk.question)],
      );
    });

    // «сами названия вопросов, которые сейчас жирным. жирный можно будет
    // тогда убрать» (the owner's task 100, 2026-12-04).
    test('a picker\'s question stands with its short name in the questions\' '
        'ink, not bold, its ? in that ink and bold, with its ways and '
        'without', () {
      const asked =
          '**Имя_1**\nКак назвать блок?\n- Копия — слово\n- Worktree'
          '\n\nЕщё вопрос без имени?\n- Да\n\n**Цвет**\nКакой?\n- **Синий**';
      for (final ways in [true, false]) {
        final page = conversationPage(
          [
            ConversationEntry(
              kind: ConversationEntryKind.question,
              text: asked,
              at: DateTime.utc(2026, 12, 4, 9),
            ),
          ],
          time: (_) => '',
          ways: ways,
        );
        final frame = page.frames.single;
        expect(frame.mark, '?');
        // «знак вопроса от пикера в Беседе сделать тоже бирюзовым», «и
        // сделай знак вопроса жирным» (the owner's task 120, 2026-12-05).
        expect(frame.markInk, MdInk.question | MdInk.bold);
        expect(frame.ink, 0, reason: 'its words in their own ink');
        expect(
          [
            for (final span in frame.spans)
              if (span.ink != MdInk.quiet)
                (page.text.substring(span.start, span.end), span.ink),
          ],
          [(r'Имя\_1', MdInk.question), ('Цвет', MdInk.question)],
          reason: 'ways: $ways',
        );
        expect(page.text, isNot(contains('**Имя')));
        expect(page.text, isNot(contains('\u001C')));
        expect(page.text, isNot(contains('\u001D')));
        expect(page.text, contains('Как назвать блок?'));
        expect(page.text.contains('**Синий**'), ways, reason: 'an option');
      }

      // An answer's words keep what they hold.
      final answered = conversationPage([
        ConversationEntry(
          kind: ConversationEntryKind.answer,
          text: '**Имя**\nслово',
          at: DateTime.utc(2026, 12, 4, 9),
        ),
      ], time: (_) => '');
      expect(answered.text, startsWith('**Имя**'));
      expect(answered.frames.single.spans, isEmpty);
      expect(answered.frames.single.markInk, 0, reason: 'its ⏺ as it was');

      // A task's number in the name stays a link, its other marks escaped.
      final numbered = conversationPage([
        ConversationEntry(
          kind: ConversationEntryKind.question,
          text: '**#97 [x]**\nВзять?\n- Да',
          at: DateTime.utc(2026, 12, 4, 9),
        ),
      ], time: (_) => '');
      final span = numbered.frames.single.spans.singleWhere(
        (span) => span.ink == MdInk.question,
      );
      expect(numbered.text.substring(span.start, span.end), startsWith('#97 '));
      expect(numbered.text.substring(span.start, span.end), endsWith(r'\[x\]'));
    });

    // «в вопросах Пикера в Беседе ответы показывай серым, как подсказки»
    // (the owner's task 123, 2026-12-05).
    test('a picker\'s question has its ways grey, as spent ways to go on, '
        'its name and itself as they were', () {
      // A question whose words open as a list stays the question, with a
      // name before it or not; the picker's entry after another one.
      const asked =
          '**Имя**\nКак назвать блок?\n- Копия — слово\n- **Worktree**'
          '\n\n- Ещё вопрос без имени?\n- Да\n\n**Цвет**\n- Какой?\n- Синий'
          '\n\n**Пусто**\nБез вариантов?';
      ({String text, List<MdFrame> frames}) page({required bool ways}) =>
          conversationPage(
            [
              ConversationEntry(
                kind: ConversationEntryKind.answer,
                text: 'Спрошу.',
                at: DateTime.utc(2026, 12, 5, 9),
              ),
              ConversationEntry(
                kind: ConversationEntryKind.question,
                text: asked,
                at: DateTime.utc(2026, 12, 5, 9),
              ),
            ],
            time: (_) => '',
            ways: ways,
          );
      List<String> grey(({String text, List<MdFrame> frames}) page) => [
        for (final span in page.frames.last.spans)
          if (span.ink == MdInk.quiet)
            page.text.substring(span.start, span.end),
      ];

      expect(grey(page(ways: true)), [
        '- Копия — слово',
        '- **Worktree**',
        '- Да',
        '- Синий',
      ]);
      // Drawn grey to the list's marker, the question's own `-` not: the
      // layout draws an item's marker apart from its words.
      final shown = page(ways: true);
      final layout = MdLayout(
        MdDoc.parse(shown.text, frames: shown.frames),
        look: MdLook.text,
        columns: 80,
      );
      final markers = <(String, bool)>[];
      for (var i = 0; i < layout.lineCount; i++) {
        final line = layout.line(i);
        final dash = line.text.indexOf('-');
        if (dash < 0) continue;
        final words = line.text.substring(dash).trim();
        markers.add((words, line.inks[dash] & MdInk.quiet != 0));
      }
      expect(markers, [
        ('- Копия — слово', true),
        ('- Worktree', true),
        ('- Ещё вопрос без имени?', false),
        ('- Да', true),
        ('- Какой?', false),
        ('- Синий', true),
      ]);
      // The ways the spent ways to go on wear.
      final spent = conversationPage(
        [
          ConversationEntry(
            kind: ConversationEntryKind.suggestions,
            text: 'дальше',
            at: DateTime.utc(2026, 12, 5, 9),
          ),
        ],
        time: (_) => '',
        working: true,
      );
      expect(spent.frames.single.ink, MdInk.quiet);
      // No ways, no grey: the Prompts' page.
      expect(grey(page(ways: false)), isEmpty);

      // An answer's list keeps its ink.
      final answered = conversationPage([
        ConversationEntry(
          kind: ConversationEntryKind.answer,
          text: 'Вот:\n- одно\n- другое',
          at: DateTime.utc(2026, 12, 5, 9),
        ),
      ], time: (_) => '');
      expect(answered.frames.single.spans, isEmpty);
    });

    test('the page\'s questions are in the questions\' paint, apart from the '
        'prompts\' and the tasks\'', () {
      for (final brightness in Brightness.values) {
        final inks = conversationPageInks(
          conversationInks(
            brightness,
            history: drawerLineColours(brightness, historyPaint),
            tasks: drawerLineColours(brightness, tasksPaint),
          ),
          brightness,
        );
        expect(
          inks.question,
          drawerLineColours(brightness, questionPaint).line,
        );
        expect(inks.question, isNot(inks.said));
        expect(inks.question, isNot(inks.task));
      }
    });

    // «можем ли мы отслеживать промпты, начинающиеся с !», then «делай,
    // только команду» (the owner, 2026-11-27). Its `!` the mark, the
    // command after it: «команды пиши не как "> !ls", а как "! ls"»
    // (2026-11-28).
    test('a command the owner ran with ! stands as he typed it', () {
      final page = conversationPage([
        ConversationEntry(
          kind: prompt,
          text: '!ls *.dart *.md | grep _test_\n  echo `date` # [x](y) <b>',
          at: DateTime.utc(2026, 11, 27, 18, 38),
        ),
      ], time: (_) => '');
      expect(page.frames.single.mark, '!');
      expect(page.text.split('  \n').map(mdPlain), [
        'ls *.dart *.md | grep _test_',
        '\u00A0\u00A0echo `date` # [x](y) <b>',
      ]);

      // Typed with a space after its `!`, the command stands as close.
      final spaced = conversationPage([
        ConversationEntry(
          kind: prompt,
          text: '! ls',
          at: DateTime.utc(2026, 11, 28, 1, 36),
        ),
      ], time: (_) => '');
      expect(spaced.frames.single.mark, '!');
      expect(mdPlain(spaced.text), 'ls');
    });
  });
  // «возьми из бэклога сдвиг места при смене названий задач и звёзд» (the
  // owner's task 97, 2026-12-04): the page writes titles and signs as they
  // are now, and the place kept at its offset went off by what they
  // changed above it.
  group('the place keeps its words as the text above it changes', () {
    AgentSession drifting({List<String> recommended = const []}) =>
        AgentSession.fromJson({
          ...agentSessionJson(state: 'idleInferred'),
          'conversation': {'key': 'claude:drift', 'length': 120},
          'summary': {
            'now': 'жду',
            'suggestions': ['дальше', 'стоп'],
            'recommended': recommended,
            'at': '2026-12-04T06:40:00.000Z',
          },
        });
    final said = [
      for (var i = 0; i < 60; i++) ...[
        ConversationEntry(
          kind: ConversationEntryKind.answer,
          text: 'drift $i: see #3, #4 and #5, then the words of entry $i',
          at: DateTime.utc(2026, 12, 4, 10, i),
        ),
        ConversationEntry(
          kind: ConversationEntryKind.suggestions,
          text: 'дальше\nстоп',
          at: DateTime.utc(2026, 12, 4, 10, i, 30),
        ),
      ],
    ];

    /// The words at the top of the page, up to the title in its line.
    String top(WidgetTester tester) {
      final at = mdGridUnder(tester, find.byType(MdGridView)).topSource!;
      final text = tester.widget<MdGridView>(find.byType(MdGridView)).text;
      return text.substring(at, (at + 12).clamp(0, text.length));
    }

    // A number the tracker comes to know, as the archive read late, is
    // made a link by the page's Markdown: the text stays as it is, and so
    // the place.
    testWidgets('a number known, a way starred, and the page opened again '
        'after another number known', (tester) async {
      final tasks = _Tasks({3: 'Heading'});
      final places = <int?>[];
      await show(
        tester,
        said: said,
        of: drifting(),
        trackerTasks: tasks,
        onPlace: places.add,
      );
      final cell = mdGridUnder(tester, find.byType(MdGridView)).cellSize;
      scrolled(tester).jumpTo(cell.height * 150);
      await tester.pump();
      final words = top(tester);
      expect(words, contains('drift'));
      expect(places.last, isNotNull);

      tasks.retitle(4, 'Other');
      await tester.pump();
      await tester.pump();
      expect(top(tester), words, reason: 'the links above grew');
      // Told where it is now: the page opens there again.
      expect(
        places.last,
        mdGridUnder(tester, find.byType(MdGridView)).topSource,
      );

      await show(
        tester,
        said: said,
        of: drifting(recommended: const ['дальше']),
        trackerTasks: tasks,
        onPlace: places.add,
      );
      expect(top(tester), words, reason: 'the ways above got their star');

      // Closed, a number comes to be known, and the page opens at its place
      // again.
      await tester.pumpWidget(const SizedBox());
      tasks.retitle(5, 'Third');
      await show(
        tester,
        place: places.last,
        said: said,
        of: drifting(recommended: const ['дальше']),
        trackerTasks: tasks,
        onPlace: places.add,
      );
      expect(top(tester), words, reason: 'opened again, more links above');
      // The lines above counted to the end, the place still there.
      await tester.pumpAndSettle();
      expect(top(tester), words);
    });
  });

  group('a place carried into the page made again', () {
    final at = DateTime.utc(2026, 12, 4, 11);
    ConversationEntry entry(
      ConversationEntryKind kind,
      String text,
      int minute,
    ) => ConversationEntry(
      kind: kind,
      text: text,
      at: at.add(Duration(minutes: minute)),
    );
    const answer = ConversationEntryKind.answer;

    test('finds its entry with entries let go above it, and stands where an '
        'entry gone stood', () {
      final kept = [for (var i = 0; i < 4; i++) entry(answer, 'answer $i', i)];
      final question = entry(
        ConversationEntryKind.question,
        '**Next**\nWhich one?\n- A\n- B\n\nWhat else?\n- C\n- D',
        10,
      );
      final picked = ConversationEntry(
        kind: ConversationEntryKind.prompt,
        text: '\u001CNext →\u001D A; \u001CWhat else? →\u001D D',
        at: question.at,
      );
      final was = [...kept, question];
      final now = pickerAnswersInPlace([...kept.skip(2), question, picked]);
      expect(now.length, 6, reason: 'the question parted under its answers');
      final before = conversationPage(was, time: (_) => '');
      final after = conversationPage(now, time: (_) => '');
      int carried(int source) =>
          conversationPlaceCarried(before, was, after, now, source);

      final third = before.text.indexOf('answer 3') + 'answer '.length;
      expect(after.text.substring(carried(third)), startsWith('3'));
      // In the question gone: at its place, the first question parted.
      final asked = before.text.indexOf('What else');
      expect(carried(asked), after.frames[2].start);
    });

    test('stands at the same words in the last entry as an entry comes in '
        'under it', () {
      final was = [
        entry(answer, 'first', 0),
        entry(
          answer,
          [
            'last: see #3 then',
            for (var line = 1; line <= 40; line++) 'line $line of the last',
          ].join('\n'),
          1,
        ),
      ];
      final now = [...was, entry(answer, 'one more', 2)];
      final before = conversationPage(was, time: (_) => '');
      final after = conversationPage(now, time: (_) => '');
      final carried = conversationPlaceCarried(
        before,
        was,
        after,
        now,
        before.text.indexOf('line 30 '),
      );
      expect(after.text.substring(carried), startsWith('line 30 '));
    });

    test('finds its own entry of two equal ones by the entry above it', () {
      final same = entry(answer, 'yes', 5);
      final was = [
        for (var i = 0; i < 3; i++) entry(answer, 'answer $i', i),
        same,
        entry(answer, 'between', 6),
        same,
        entry(answer, 'after', 7),
      ];
      final now = was.skip(1).toList();
      final before = conversationPage(was, time: (_) => '');
      final after = conversationPage(now, time: (_) => '');
      expect(
        conversationPlaceCarried(
          before,
          was,
          after,
          now,
          before.frames[3].start,
        ),
        after.frames[2].start,
      );
    });
  });
  // «показ вопроса разрешения в Беседе» (the owner's task 195): the
  // question the session waits on stands at the page's end, after the
  // prompts sent, while it is asked; a press on it shows the console.
  // «окно держит отправленный промпт ... около 3 секунд» (the owner's
  // task 258): held, it stands last, quiet, Esc to take it back said where
  // its time will stand; sent, its time there, on the same line.
  group('a prompt held', () {
    final key = sentKeyOf(session);
    tearDown(() {
      heldSends.forget();
      sentPrompts.forget(key);
    });
    List<MdFrame> frames(WidgetTester tester) =>
        tester.widget<MdGridView>(find.byType(MdGridView)).frames;
    String text(WidgetTester tester) =>
        tester.widget<MdGridView>(find.byType(MdGridView)).text;
    // The count and Esc right under a held send, not in its time's place:
    // «счётчик ... нужно ровно под отправленным текстом» (the owner, task
    // 330's trial).
    String? under(WidgetTester tester, MdFrame frame) {
      final all = frames(tester);
      final at = all.indexOf(frame);
      // As drawn: the digit of now over the page's `3`.
      final swaps = tester.widget<MdGridView>(find.byType(MdGridView)).swaps;
      final page = String.fromCharCodes([
        for (final (i, unit) in text(tester).codeUnits.indexed)
          swaps[i]?.codeUnitAt(0) ?? unit,
      ]);
      final end = at + 1 < all.length ? all[at + 1].start : page.length;
      final said = page.substring(frame.start, end).trimRight();
      return RegExp(r'  \n(.+) · Esc — вернуть$').firstMatch(said)?.group(1);
    }

    void hold() => heldSends.hold(
      session.id,
      HeldSend(
        kind: HeldKind.prompt,
        text: 'почини тесты',
        go: () => sentPrompts.add(key, 'почини тесты'),
        back: () {},
      ),
    );

    // «во время смены счётчика лента дёргается» (the owner, task 330's
    // trial): the page laid out anew each second counted a long page's
    // lines from its end again, its scroll a third as long for a frame.
    testWidgets('a long page counts down without being laid out anew: '
        'its scroll stays as long', (tester) async {
      final long = [
        for (var i = 0; i < 200; i++)
          ConversationEntry(
            kind: ConversationEntryKind.answer,
            text: 'ответ $i ' * 12,
            at: DateTime.utc(2026, 12, 14, 10, i % 60),
          ),
      ];
      await show(tester, said: long);
      await tester.pump(Duration.zero);
      hold();
      await tester.pump();
      await tester.pump(Duration.zero);
      await tester.pump(Duration.zero);
      ScrollPosition position() => tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(MdGridView),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      // The page's lines are counted by portions of real time: under load
      // three pumps left a part of them, and the scroll grew in the loop.
      var extent = position().maxScrollExtent;
      for (var same = 0; same < 3; same++) {
        await tester.pump(Duration.zero);
        if (position().maxScrollExtent == extent) continue;
        extent = position().maxScrollExtent;
        same = -1;
      }
      final page = text(tester);
      final digits = <String?>[];
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        expect(position().maxScrollExtent, extent, reason: '${i * 50} ms');
        expect(position().pixels, extent, reason: 'at its end');
        expect(text(tester), page, reason: 'the same text');
        digits.add(under(tester, frames(tester).last));
      }
      expect(digits.toSet(), {'3', '2', '1'});
      await tester.pump(const Duration(seconds: 70));
    });

    testWidgets('stands last, quiet, counting down in thirds; sent, '
        'its time on the same line', (tester) async {
      await show(tester);
      hold();
      await tester.pump();
      final page = text(tester);
      final last = frames(tester).last;
      expect(page.substring(last.start), 'почини тесты  \n3 · Esc — вернуть');
      expect(under(tester, last), '3');
      expect(last.ink, MdInk.said | MdInk.quiet);
      final count = frames(tester).length;
      await tester.pump(const Duration(seconds: 1));
      expect(under(tester, frames(tester).last), '2');
      await tester.pump(const Duration(seconds: 1));
      expect(under(tester, frames(tester).last), '1');
      await tester.pump(const Duration(seconds: 1));
      final sent = frames(tester).last;
      expect(frames(tester), hasLength(count), reason: 'the same line');
      expect(text(tester).substring(sent.start), 'почини тесты');
      expect(sent.aside, matches(RegExp(r'^\d\d:\d\d$')));
      expect(sent.ink, MdInk.said | MdInk.quiet);
    });

    HeldSend decide() {
      final send = HeldSend(
        kind: HeldKind.offer,
        said: '✓ Снять · #330 «Тесты»',
        go: () {},
        back: () {},
      );
      heldSends.hold(session.id, send);
      return send;
    }

    HeldSend pick() {
      final send = HeldSend(
        kind: HeldKind.picker,
        picker: 'p1',
        questions: const [
          PickerQuestion(
            question: 'Какой цвет?',
            header: 'Цвет',
            options: [PickerOption(label: 'Красный', description: 'Тёплый')],
          ),
          PickerQuestion(question: 'Размер?', options: []),
        ],
        answers: const ['Красный', null],
        go: () {},
        back: () {},
      );
      heldSends.hold(session.id, send);
      return send;
    }

    testWidgets('a decision counts down without spending agent suggestions', (
      tester,
    ) async {
      await show(
        tester,
        said: [
          ConversationEntry(
            kind: ConversationEntryKind.suggestions,
            text: 'дальше',
            at: DateTime.utc(2026, 12, 14),
          ),
        ],
      );
      heldSends.delay = const Duration(seconds: 1);
      addTearDown(() => heldSends.delay = heldSendDelay);
      final decision = decide();
      await tester.pump();
      expect(text(tester), contains(decision.said));
      expect(frames(tester).first.ink & MdInk.quiet, 0);
      expect(frames(tester).last.ink, MdInk.said | MdInk.quiet);
      expect(frames(tester).last.mark, '❯');
      expect(under(tester, frames(tester).last), '3');
      heldSends.delay = heldSendDelay;
      await tester.pump(const Duration(milliseconds: 334));
      expect(under(tester, frames(tester).last), '2');
      await tester.pump(const Duration(milliseconds: 333));
      expect(under(tester, frames(tester).last), '1');
      await tester.pump(const Duration(milliseconds: 333));
      expect(text(tester), 'дальше');
    });

    testWidgets(
      'each send has its own digit and the earliest change wakes the page',
      (tester) async {
        await show(tester, said: []);
        hold();
        await tester.pump(const Duration(milliseconds: 500));
        decide();
        await tester.pump(const Duration(milliseconds: 500));
        pick();
        await tester.pump();
        List<String?> labels() =>
            frames(tester).map((frame) => under(tester, frame)).toList();
        // The count under the last of the picker's pair: its second
        // question, sent unanswered.
        expect(labels(), ['2', '3', null, null, null, '3']);
        expect(frames(tester)[2].mark, '?');
        expect(frames(tester)[3].mark, '❯');
        expect(frames(tester)[3].close, isTrue);
        expect(
          frames(tester).every((frame) => frame.ink & MdInk.quiet != 0),
          isTrue,
        );
        expect(text(tester), contains('Красный — Тёплый'));
        expect(text(tester), contains('Размер?'));
        await tester.pump(const Duration(milliseconds: 500));
        expect(labels(), ['2', '2', null, null, null, '3']);
        await tester.pump(const Duration(milliseconds: 500));
        expect(labels(), ['1', '2', null, null, null, '2']);
        heldSends.undoAll(session.id);
        await tester.pump();
        expect(find.byType(MdGridView), findsNothing);
      },
    );

    testWidgets(
      'a prompt waiting out compaction has its own words even at zero delay',
      (tester) async {
        await show(tester, said: []);
        addTearDown(() => heldSends.delay = heldSendDelay);
        heldSends
          ..compacting({session.id})
          ..delay = Duration.zero;
        hold();
        heldSends.delay = heldSendDelay;
        hold();
        await tester.pump();
        expect(under(tester, frames(tester).first), 'сжимает контекст');
        expect(under(tester, frames(tester).last), '3');
        await tester.pump(const Duration(seconds: 1));
        expect(under(tester, frames(tester).last), '2');
        await tester.pump(const Duration(seconds: 2));
        expect(
          frames(tester).map((frame) => under(tester, frame)),
          everyElement('сжимает контекст'),
        );
        heldSends.undoAll(session.id);
        await tester.pump();
        expect(find.byType(MdGridView), findsNothing);
      },
    );

    testWidgets(
      'a sent picker stays until a newer answered question replaces it',
      (tester) async {
        await show(tester, said: []);
        final picked = pick();
        await tester.pump();
        final before = text(tester);
        await tester.pump(heldSendDelay);
        // Sent, the pair stays; its count and Esc go.
        expect(
          text(tester),
          before.replaceAll(RegExp(r'  \n\d · Esc — вернуть'), ''),
        );
        expect(under(tester, frames(tester).first), isNot('1'));
        Future<void> readAt(DateTime at, int length) => show(
          tester,
          of: AgentSession.fromJson({
            ...agentSessionJson(state: 'idleInferred'),
            'conversation': {'key': 'claude:abc', 'length': length},
          }),
          said: [
            ConversationEntry(
              kind: ConversationEntryKind.question,
              text: 'Новый вопрос?',
              at: at,
            ),
            ConversationEntry(
              kind: ConversationEntryKind.prompt,
              text: 'Новый ответ',
              at: at,
            ),
          ],
        );
        await readAt(picked.at, 61);
        expect(text(tester), contains('Какой цвет?'));
        await readAt(picked.at.add(const Duration(seconds: 1)), 62);
        expect(text(tester), isNot(contains('Какой цвет?')));
        expect(text(tester), contains('Новый ответ'));
        expect(frames(tester), hasLength(2));
      },
    );

    testWidgets('a sent picker expires after a minute without another read', (
      tester,
    ) async {
      await show(tester, said: []);
      pick();
      await tester.pump(heldSendDelay);
      await tester.pump(const Duration(seconds: 59));
      expect(text(tester), contains('Какой цвет?'));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(MdGridView), findsNothing);
    });

    testWidgets('at once leaves no decision or picker on the page', (
      tester,
    ) async {
      await show(tester);
      final before = text(tester);
      heldSends.delay = Duration.zero;
      addTearDown(() => heldSends.delay = heldSendDelay);
      decide();
      pick();
      await tester.pump();
      expect(text(tester), before);
      expect(heldSends.undoAll(session.id), isFalse);
    });

    testWidgets('taken back, it is gone from the page', (tester) async {
      await show(tester);
      hold();
      await tester.pump();
      expect(text(tester), contains('почини тесты'));
      heldSends.undoLast(session.id);
      await tester.pump();
      expect(text(tester), isNot(contains('почини тесты')));
    });

    testWidgets('the filter of tasks shows it not', (tester) async {
      await show(
        tester,
        filter: HistoryFilter.tasks,
        said: [
          ConversationEntry(
            kind: ConversationEntryKind.task,
            text: 'задача',
            at: DateTime.utc(2026),
          ),
        ],
      );
      hold();
      decide();
      pick();
      await tester.pump();
      expect(text(tester), 'задача');
      heldSends.undoAll(session.id);
      await tester.pump();
    });
  });

  group('the question of permission', () {
    ConversationEntry entry(ConversationEntryKind kind, String text, int at) =>
        ConversationEntry(
          kind: kind,
          text: text,
          // Long before now: a prompt sent now is not one of them.
          at: DateTime.utc(2020, 1, 1, 10, at),
        );
    final said = [
      entry(ConversationEntryKind.prompt, 'запушь', 0),
      entry(ConversationEntryKind.task, 'выкладка', 1),
      entry(ConversationEntryKind.answer, 'пушу', 2),
    ];
    AgentSession asking({
      Object? ask = const {
        'tool': 'Bash',
        'what': 'git push origin main',
        'at': '2026-12-09T10:03:00Z',
      },
      Map<String, Object?>? picker,
    }) => AgentSession.fromJson({
      ...agentSessionJson(state: 'waitingPermission'),
      'conversation': {'key': 'claude:abc', 'length': 3},
      'permission_ask': ?ask,
      'picker': ?picker,
    });
    String text(WidgetTester tester) =>
        tester.widget<MdGridView>(find.byType(MdGridView)).text;
    List<MdFrame> frames(WidgetTester tester) =>
        tester.widget<MdGridView>(find.byType(MdGridView)).frames;
    const shown = 'Ждёт разрешения: **Bash**\n```\ngit push origin main\n```';

    /// The page's lines as they are drawn, the marks of markdown gone.
    List<String> drawn(WidgetTester tester) {
      final view = tester.widget<MdGridView>(find.byType(MdGridView));
      final laid = MdLayout(
        MdDoc.parse(view.text, frames: view.frames),
        look: MdLook.text,
        columns: 100,
      );
      return [
        for (var line = 0; line < laid.lineCount; line++)
          laid.line(line).text.trimRight(),
      ];
    }

    testWidgets('stands last, after the prompts sent, and goes with a '
        'snapshot without it', (tester) async {
      final key = sentKeyOf(asking());
      addTearDown(() => sentPrompts.forget(key));
      sentPrompts.add(key, 'и тэг тоже');
      await show(tester, said: said, of: asking());
      final page = text(tester);
      expect(page, endsWith(shown));
      expect(
        page.indexOf('и тэг тоже'),
        allOf(isNot(-1), lessThan(page.indexOf('Ждёт разрешения'))),
      );
      final last = frames(tester).last;
      expect(page.substring(last.start), shown);
      expect(last.mark, '?');
      expect(last.markInk, MdInk.asking | MdInk.bold);

      await show(tester, said: said, of: asking(ask: null));
      expect(text(tester), isNot(contains('Ждёт разрешения')));
      expect(frames(tester).map((frame) => frame.mark), isNot(contains('?')));
    });

    testWidgets("the tool's name in bold, the line in a block of code", (
      tester,
    ) async {
      // Asked today, at the start of the local day: a time of another day
      // takes its day's word, «вчера 10:03», and the case went red the day
      // after it was written, when it asked at a date of its own.
      final today = DateTime.now();
      final at = DateTime(today.year, today.month, today.day).toUtc();
      await show(
        tester,
        said: said,
        of: asking(
          ask: {
            'tool': 'Bash',
            'what': 'git push origin main',
            'at': at.toIso8601String(),
          },
        ),
      );
      final lines = drawn(tester).where((line) => line.isNotEmpty).toList();
      // Its time on the right, as every entry's.
      expect(
        lines[lines.length - 2],
        matches(RegExp(r'^\? Ждёт разрешения: Bash +\d\d:\d\d$')),
      );
      expect(lines.last.trim(), 'git push origin main');
    });

    test('the fence is longer than any run of backticks in the line', () {
      String words(String tool) => 'Ждёт разрешения: $tool';
      final at = DateTime.utc(2026, 12, 9, 10);
      expect(
        permissionAskText(
          PermissionAsk(tool: 'Bash', what: 'echo ```x``` `y`', at: at),
          words,
        ),
        'Ждёт разрешения: **Bash**\n````\necho ```x``` `y`\n````',
      );
      expect(
        permissionAskText(
          PermissionAsk(tool: 'mcp__srv__do_it', at: at),
          words,
        ),
        r'Ждёт разрешения: **mcp\_\_srv\_\_do\_it**',
        reason: "the name's marks are its own letters, no code block",
      );
    });

    testWidgets('backticks in the line stay in its block', (tester) async {
      await show(
        tester,
        said: said,
        of: asking(
          ask: const {
            'tool': 'Bash',
            'what': 'echo ```x```',
            'at': '2026-12-09T10:03:00Z',
          },
        ),
      );
      expect(text(tester), endsWith('\n````\necho ```x```\n````'));
      expect(
        drawn(tester).lastWhere((line) => line.isNotEmpty).trim(),
        'echo ```x```',
      );
    });

    testWidgets('none while the picker stands', (tester) async {
      await show(
        tester,
        said: said,
        of: asking(
          picker: {
            'id': 'p1',
            'session_id': 'abc',
            'since': '2026-12-09T10:03:00Z',
            'questions': [
              {
                'question': 'Какой цвет?',
                'header': 'Цвет',
                'options': [
                  {'label': 'Красный'},
                  {'label': 'Зелёный'},
                ],
              },
            ],
          },
        ),
      );
      expect(text(tester), isNot(contains('Ждёт разрешения')));
    });

    testWidgets('with the prompts, not with the tasks', (tester) async {
      await show(
        tester,
        said: said,
        of: asking(),
        filter: HistoryFilter.prompts,
      );
      expect(text(tester), endsWith(shown));
      await show(tester, said: said, of: asking(), filter: HistoryFilter.tasks);
      expect(text(tester), isNot(contains('Ждёт разрешения')));
    });

    for (final filter in [HistoryFilter.all, HistoryFilter.prompts]) {
      testWidgets('a press on it in ${filter.name} shows the console', (
        tester,
      ) async {
        var consoles = 0;
        final whole = <MdRange>[];
        await show(
          tester,
          said: said,
          of: asking(),
          filter: filter,
          onConsole: () => consoles++,
          onWhole: whole.add,
        );
        // A short page rests on the bottom: its last line is the
        // question's.
        final grid = tester.getRect(find.byType(MdGridView));
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        addTearDown(gesture.removePointer);
        await gesture.moveTo(Offset(grid.left + 20, grid.bottom - 2));
        await tester.pump();
        // On the whole page the hand, as over a way to go on; a filtered
        // page lights the entry under the pointer instead.
        if (filter == HistoryFilter.all) {
          expect(
            RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
            SystemMouseCursors.click,
          );
        }
        await tester.tapAt(
          Offset(grid.left + 20, grid.bottom - 2),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        expect(consoles, 1);
        expect(whole, isEmpty);

        // A press on the prompt above it is the page's own.
        consoles = 0;
        await tester.tapAt(
          Offset(grid.left + 20, grid.top + 2),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        expect(consoles, 0);
      });
    }

    /// The answers the window may give, under the question while the guard
    /// holds it (the owner on the trial of task 195: «список с ответом из
    /// Беседы, как у пикера»).
    group('its answers', () {
      setUp(permissionPresses.clear);
      tearDown(permissionPresses.clear);
      const offered = {
        'tool': 'Bash',
        'what': 'rtk git log --oneline -5',
        'at': '2026-12-09T10:03:00Z',
        'id': 'q1',
        'session_id': 'abc',
        'options': [
          {'kind': 'allow'},
          {'kind': 'rule', 'text': 'rtk git *'},
          {'kind': 'deny'},
        ],
      };

      /// The last [count] lines of the page as drawn.
      List<String> answers(WidgetTester tester, {int count = 3}) {
        final lines = drawn(tester).where((line) => line.isNotEmpty).toList();
        return [
          for (final line in lines.sublist(lines.length - count))
            line.replaceAll('\u00A0', ' '),
        ];
      }

      /// The middle of the page's last entry's [line], from its first,
      /// past the mark, on the screen.
      Offset lineAt(WidgetTester tester, int line) {
        final grid = tester.getRect(find.byType(MdGridView));
        final view = tester.state<MdGridViewState>(find.byType(MdGridView));
        final span = view.linesBetween(frames(tester).last.start, null)!;
        return Offset(
          grid.left + 40,
          grid.top + span.top + view.linePitch! * (line + 0.5),
        );
      }

      Future<void> press(WidgetTester tester, int line) async {
        await tester.tapAt(lineAt(tester, line), kind: PointerDeviceKind.mouse);
        await tester.pump();
      }

      testWidgets('stand numbered under the question, their words plain', (
        tester,
      ) async {
        await show(
          tester,
          said: said,
          of: asking(ask: offered),
          onAnswerPermission: (_, _) async => true,
        );
        expect(answers(tester), [
          '› 1. Да',
          '  2. Да, и больше не спрашивать: rtk git *',
          '  3. Нет',
        ]);
        final last = frames(tester).last;
        expect(last.mark, '›');
        expect(last.links, isFalse);
        // No list: «1.» escaped, each line its own, no code in them.
        expect(
          text(tester).substring(last.start),
          '1\\. Да  \n'
          '2\\. Да\\, и больше не спрашивать\\: rtk git \\*  \n'
          '3\\. Нет',
        );
        expect(
          last.spans.map((span) => span.ink),
          everyElement(MdInk.said | MdInk.quiet),
        );
      });

      /// A question whose rule takes more than a line of a narrow page.
      const long = {
        'tool': 'Bash',
        'what': 'rtk flutter test test/console/conversation_view_test.dart',
        'at': '2026-12-09T10:03:00Z',
        'id': 'q1',
        'session_id': 'abc',
        'options': [
          {'kind': 'allow'},
          {
            'kind': 'rule',
            'text':
                "rtk flutter test --plain-name 'the question of permission' "
                'test/console/*',
          },
          {'kind': 'deny'},
        ],
      };

      /// The page's lines as the grid draws them.
      List<String> gridLines(WidgetTester tester) => [
        for (final line in mdGridDrawn(tester, find.byType(MdGridView)))
          line.replaceAll('\u00A0', ' '),
      ];

      testWidgets('a long one wraps under its words, past its number, '
          'chosen or not', (tester) async {
        await show(
          tester,
          width: 420,
          said: said,
          of: asking(ask: long),
          onAnswerPermission: (_, _) async => true,
        );
        void wrapsUnderWords() {
          final lines = gridLines(tester);
          final first = lines.indexWhere(
            (line) => line.contains('2. Да, и больше'),
          );
          expect(first, isNot(-1));
          final words = lines[first].indexOf('Да, и больше');
          final next = lines[first + 1];
          expect(next.trim(), isNot(startsWith('3.')), reason: 'it wraps');
          expect(next.length - next.trimLeft().length, words, reason: next);
        }

        wrapsUnderWords();
        await press(tester, 0);
        expect(gridLines(tester), contains(startsWith('› ✓ 1. Да')));
        wrapsUnderWords();
      });

      testWidgets('the pointer on a wrapped one lights all its lines', (
        tester,
      ) async {
        await show(
          tester,
          width: 420,
          said: said,
          of: asking(ask: long),
          onAnswerPermission: (_, _) async => true,
        );
        final lines = gridLines(tester);
        final first = lines.indexWhere(
          (line) => line.contains('2. Да, и больше'),
        );
        final third = lines.indexWhere((line) => line.contains('3. Нет'));
        final count = third - first;
        expect(count, greaterThan(1), reason: 'it wraps');
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        addTearDown(gesture.removePointer);
        // On its second line's words.
        final grid = tester.getRect(find.byType(MdGridView));
        await gesture.moveTo(Offset(grid.left + 120, lineAt(tester, 2).dy));
        await tester.pump();
        final rects = <Rect>[];
        expect(
          find.byKey(const ValueKey('conversation-way-lit')),
          paints..everything((method, arguments) {
            if (method == #drawRect) rects.add(arguments[0] as Rect);
            return true;
          }),
        );
        expect(rects, hasLength(count));
        final pitch = rects.first.height;
        for (final (line, rect) in rects.indexed) {
          expect(rect.top, moreOrLessEquals(rects.first.top + line * pitch));
        }
        // Its first line from its number, the rest from its words.
        expect(rects[1].left, greaterThan(rects.first.left));
      });

      testWidgets('none without a way to send them, nor without answers', (
        tester,
      ) async {
        await show(
          tester,
          said: said,
          of: asking(ask: offered),
        );
        expect(text(tester), isNot(contains('Да, и больше')));
        await show(
          tester,
          said: said,
          of: asking(),
          onAnswerPermission: (_, _) async => true,
        );
        expect(text(tester), isNot(contains('1\\. Да')));
      });

      testWidgets('in English as Claude Code words them', (tester) async {
        await show(
          tester,
          said: said,
          of: asking(ask: offered),
          locale: const Locale('en'),
          onAnswerPermission: (_, _) async => true,
        );
        expect(answers(tester), [
          '› 1. Yes',
          "  2. Yes, and don't ask again: rtk git *",
          '  3. No',
        ]);
      });

      testWidgets('a press sends the answer pressed, which then stands '
          'chosen, the rest quiet and taking no press', (tester) async {
        final sent = <(String?, int)>[];
        final taken = Completer<bool?>();
        await show(
          tester,
          said: said,
          of: asking(ask: offered),
          onAnswerPermission: (ask, option) {
            sent.add((ask.id, option));
            return taken.future;
          },
        );
        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        addTearDown(gesture.removePointer);
        await gesture.moveTo(lineAt(tester, 1));
        await tester.pump();
        expect(
          RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
          SystemMouseCursors.click,
        );
        await gesture.moveTo(tester.getRect(find.byType(MdGridView)).topLeft);
        await tester.pump();
        await press(tester, 1);
        expect(sent, [('q1', 1)]);
        // Chosen at once, before the helper says.
        expect(answers(tester), [
          '›   1. Да',
          '  ✓ 2. Да, и больше не спрашивать: rtk git *',
          '    3. Нет',
        ]);
        expect(frames(tester).last.spans.map((span) => span.ink), [
          MdInk.quiet,
          MdInk.said | MdInk.bold,
          MdInk.quiet,
        ]);

        taken.complete(true);
        await tester.pump();
        await press(tester, 2);
        expect(sent, hasLength(1), reason: 'the first answer wins');
        expect(
          answers(tester)[1],
          '  ✓ 2. Да, и больше не спрашивать: rtk git *',
        );
      });

      testWidgets('the one chosen stays once the helper lets the answers '
          'go, the session still waiting', (tester) async {
        await show(
          tester,
          said: said,
          of: asking(ask: offered),
          onAnswerPermission: (_, _) async => true,
        );
        await press(tester, 2);
        // «Нет»: the helper took it and let the question's answers go.
        final bare = Map.of(offered)
          ..remove('id')
          ..remove('session_id')
          ..remove('options');
        await show(
          tester,
          said: said,
          of: asking(ask: bare),
          onAnswerPermission: (_, _) async => true,
        );
        expect(answers(tester).last, '  ✓ 3. Нет');
        // Another question says nothing of it.
        await show(
          tester,
          said: said,
          of: asking(ask: {...offered, 'id': 'q2', 'what': 'git status'}),
          onAnswerPermission: (_, _) async => true,
        );
        expect(answers(tester).last, '  3. Нет');
      });

      testWidgets('too late: the answers quiet, the note under them', (
        tester,
      ) async {
        final sent = <int>[];
        await show(
          tester,
          said: said,
          of: asking(ask: offered),
          onAnswerPermission: (_, option) async {
            sent.add(option);
            return false;
          },
        );
        await press(tester, 0);
        expect(sent, [0]);
        expect(answers(tester, count: 4), [
          '› 1. Да',
          '  2. Да, и больше не спрашивать: rtk git *',
          '  3. Нет',
          '     Вопрос уже снят — ответили в терминале',
        ]);
        final spans = frames(tester).last.spans;
        expect(
          spans.take(3).map((span) => span.ink),
          everyElement(MdInk.quiet),
        );
        expect(spans.last.ink, MdInk.quiet | MdInk.italic);
        await press(tester, 0);
        expect(sent, [0], reason: 'the question is gone');
      });

      testWidgets('not sent: a note in red, and the answers are pressed '
          'again', (tester) async {
        final sent = <int>[];
        await show(
          tester,
          said: said,
          of: asking(ask: offered),
          onAnswerPermission: (_, option) async {
            sent.add(option);
            return sent.length == 1 ? null : true;
          },
        );
        await press(tester, 0);
        expect(answers(tester, count: 1).single.trim(), startsWith('Не дошло'));
        expect(
          frames(tester).last.spans.last.ink,
          MdInk.failure | MdInk.italic,
        );
        await press(tester, 0);
        expect(sent, [0, 0]);
        expect(answers(tester).first, '› ✓ 1. Да');
      });

      testWidgets('a press beside their words answers nothing', (tester) async {
        final sent = <int>[];
        await show(
          tester,
          said: said,
          of: asking(ask: offered),
          onAnswerPermission: (_, option) async {
            sent.add(option);
            return true;
          },
        );
        final grid = tester.getRect(find.byType(MdGridView));
        await tester.tapAt(
          Offset(grid.right - 40, lineAt(tester, 2).dy),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump();
        expect(sent, isEmpty);
      });

      testWidgets('with the prompts a press answers too, with the tasks '
          'none stands', (tester) async {
        final sent = <int>[];
        await show(
          tester,
          said: said,
          of: asking(ask: offered),
          filter: HistoryFilter.prompts,
          onAnswerPermission: (_, option) async {
            sent.add(option);
            return true;
          },
        );
        expect(answers(tester).first, '› 1. Да');
        await press(tester, 1);
        expect(sent, [1]);
        await show(
          tester,
          said: said,
          of: asking(ask: offered),
          filter: HistoryFilter.tasks,
          onAnswerPermission: (_, _) async => true,
        );
        expect(text(tester), isNot(contains('1\\. Да')));
      });

      testWidgets('none while the picker stands', (tester) async {
        await show(
          tester,
          said: said,
          of: AgentSession.fromJson({
            ...agentSessionJson(state: 'waitingPermission'),
            'conversation': {'key': 'claude:abc', 'length': 3},
            'permission_ask': offered,
            'picker': {
              'id': 'p1',
              'session_id': 'abc',
              'since': '2026-12-09T10:03:00Z',
              'questions': [
                {
                  'question': 'Какой цвет?',
                  'header': 'Цвет',
                  'options': [
                    {'label': 'Красный'},
                    {'label': 'Зелёный'},
                  ],
                },
              ],
            },
          }),
          onAnswerPermission: (_, _) async => true,
        );
        expect(text(tester), isNot(contains('1\\. Да')));
      });
    });
  });

  // Task 405: «картинка, отправленная с сообщением, стоит в Беседе у этого
  // сообщения так же, как в ленте задачи».
  group('the pictures of a prompt', () {
    late Directory folder;
    setUp(() => folder = Directory.systemTemp.createTempSync('pictures-'));
    tearDown(() => folder.deleteSync(recursive: true));

    String picture(String name, int width, int height) {
      final path = '${folder.path}/$name';
      final bytes = [..._png];
      for (var i = 0; i < 4; i++) {
        bytes[16 + i] = (width >> (24 - 8 * i)) & 0xff;
        bytes[20 + i] = (height >> (24 - 8 * i)) & 0xff;
      }
      File(path).writeAsBytesSync(bytes);
      return path;
    }

    AgentSession sized(int length) => AgentSession.fromJson({
      ...agentSessionJson(state: 'idleInferred'),
      'conversation': {'key': 'claude:abc', 'length': length},
    });
    final at = DateTime.utc(2026, 12, 21, 10);
    ConversationEntry prompt(String text, [List<String> pictures = const []]) =>
        ConversationEntry(
          kind: ConversationEntryKind.prompt,
          text: text,
          at: at,
          pictures: pictures,
        );
    List<MdFrame> frames(WidgetTester tester) =>
        tester.widget<MdGridView>(find.byType(MdGridView)).frames;
    final image = find.byWidgetPredicate(
      (widget) => switch (widget.key) {
        ValueKey<String>(:final value) => value.startsWith(
          'conversation-image-',
        ),
        _ => false,
      },
    );

    testWidgets('stand over its words in room of their own, a command none', (
      tester,
    ) async {
      final red = picture('red.png', 120, 60);
      await show(
        tester,
        of: sized(2),
        said: [
          prompt('[Image #1] какого цвета?', [red]),
          prompt('!ls', [red]),
        ],
      );
      await tester.pump();
      final room = frames(tester).map((frame) => frame.room).toList();
      expect(room[0], greaterThan(0));
      expect(room[1], 0, reason: 'a command has no pictures');
      expect(image, findsOneWidget);
      final grid = mdGridUnder(tester, find.byType(MdGridView));
      final drawn = tester.getRect(image);
      // The room is the blank lines over the words: the picture fills them.
      expect(drawn.height, closeTo(room[0] * grid.cellSize.height, 0.5));
      final words = mdGridDrawn(tester, find.byType(MdGridView));
      final line = words.indexWhere((each) => each.contains('какого цвета'));
      expect(
        words.take(line).where((each) => each.trim().isEmpty).length,
        greaterThanOrEqualTo(room[0]),
        reason: 'blank lines over the words, the picture in them',
      );
    });

    testWidgets('a press opens one beside the console', (tester) async {
      final red = picture('red.png', 120, 60);
      final opened = <String>[];
      await show(
        tester,
        of: sized(1),
        said: [
          prompt('вот', [red]),
        ],
        onOpenFile: opened.add,
      );
      await tester.tap(image);
      expect(opened, [red]);
    });

    // The review of task 405, stage review, round 1, finding 7: the press
    // of a picture went to the filtered page under it too, which opened the
    // whole conversation.
    testWidgets('a press of one on a filtered page opens it alone', (
      tester,
    ) async {
      final red = picture('red.png', 120, 60);
      final opened = <String>[];
      final whole = <MdRange>[];
      await show(
        tester,
        of: sized(1),
        said: [
          prompt('вот', [red]),
        ],
        filter: HistoryFilter.prompts,
        onWhole: whole.add,
        onOpenFile: opened.add,
      );
      await tester.pump();
      await tester.tap(image, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(seconds: 1));
      expect(opened, [red]);
      expect(whole, isEmpty);

      // The next press of the page opens its entry.
      final grid = tester.getRect(find.byType(MdGridView));
      await tester.tapAt(
        Offset(grid.center.dx, grid.bottom - 2),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(seconds: 1));
      expect(whole, hasLength(1));
    });

    testWidgets('the same picture sent thrice stands thrice', (tester) async {
      // Three pastes of one picture come as one file named by its bytes.
      final red = picture('red.png', 120, 60);
      final opened = <String>[];
      await show(
        tester,
        of: sized(1),
        said: [
          prompt('[Image #1] [Image #2] [Image #3] вот', [red, red, red]),
        ],
        onOpenFile: opened.add,
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(image, findsNWidgets(3));
      await tester.tap(image.last);
      expect(opened, [red]);
    });

    testWidgets('a message of pictures alone has a blank line under them', (
      tester,
    ) async {
      final red = picture('red.png', 120, 60);
      await show(
        tester,
        of: sized(1),
        said: [
          prompt('', [red]),
        ],
      );
      final page = tester.widget<MdGridView>(find.byType(MdGridView));
      expect(page.text, trackerPictureFill);
      expect(image, findsOneWidget);
    });

    testWidgets('one whose file is gone takes no room', (tester) async {
      await show(
        tester,
        of: sized(1),
        said: [
          prompt('[Image #1] вот', ['${folder.path}/gone.png']),
        ],
      );
      expect(frames(tester).single.room, 0);
      expect(image, findsNothing);
    });

    testWidgets("pictures come to a prompt read before: codex's", (
      tester,
    ) async {
      final red = picture('red.png', 120, 60);
      await show(tester, of: sized(1), said: [prompt('вот')]);
      expect(frames(tester).single.room, 0);
      await show(
        tester,
        of: sized(2),
        said: [
          prompt('вот', [red]),
        ],
      );
      expect(frames(tester).single.room, greaterThan(0));
      expect(image, findsOneWidget);
    });

    testWidgets('a narrow window lays them out again', (tester) async {
      final tall = picture('tall.png', 600, 600);
      await show(
        tester,
        of: sized(1),
        said: [
          prompt('вот', [tall]),
        ],
      );
      final wide = frames(tester).single.room;
      await show(
        tester,
        of: sized(1),
        width: 200,
        said: [
          prompt('вот', [tall]),
        ],
      );
      await tester.pump();
      final narrow = frames(tester).single.room;
      expect(narrow, lessThan(wide));
      expect(narrow, greaterThan(0));
    });
  });

  // «нужна не текущая задача, а та задача, которой принадлежит переписка
  // в окне истории. у сливеров есть возможность строку списка делать
  // заголовком. вот это нужно» (the owner, 2026-11-22); «надо вернуть его
  // вместо нынешней сводки» (task 614, 2026-12-29).
  group('pins', () {
    const task = ConversationEntryKind.task;
    const step = ConversationEntryKind.now;
    const prompt = ConversationEntryKind.prompt;
    const answer = ConversationEntryKind.answer;
    final pins = find.byWidgetPredicate(
      (widget) => switch (widget.key) {
        ValueKey<String>(:final value) => RegExp(
          r'^conversation-pin-\w+-\d+$',
        ).hasMatch(value),
        _ => false,
      },
    );
    final rule = find.byKey(const ValueKey('conversation-pins-rule'));
    final page = find.byType(MdGridView);
    Finder pin(ConversationPin pin, [int index = 0]) =>
        find.byKey(conversationPinKey(pin, index));

    /// What each row of the header says: its sign, words and time.
    List<String> header(WidgetTester tester) => [
      for (final row in pins.evaluate())
        [
          for (final text in tester.widgetList<Text>(
            find.descendant(
              of: find.byWidget(row.widget),
              matching: find.byType(Text),
            ),
          ))
            (text.data ?? text.textSpan!.toPlainText()).replaceAll(
              '\u2060',
              '',
            ),
        ].join(' '),
    ];

    ConversationEntry said(
      ConversationEntryKind kind,
      String text,
      int minute,
    ) => ConversationEntry(
      kind: kind,
      text: text,
      at: DateTime.utc(2026, 11, 12, 8, minute),
    );
    List<ConversationEntry> answers(String of, int from) => [
      for (var i = 0; i < 40; i++) said(answer, '$of $i', from + i),
    ];
    // 0 the prompt, 1 a task, 2 its step, 3–42 their answers; 43 the next
    // prompt, 44 its task, 45 its step, 46–85 theirs.
    final two = [
      said(prompt, 'почини панель', 0),
      said(task, 'Чиню панель', 1),
      said(step, 'читаю тесты', 2),
      ...answers('панель', 3),
      said(prompt, 'почини окно', 60),
      said(task, 'Чиню окно', 61),
      said(step, 'читаю окно', 62),
      ...answers('окно', 63),
    ];

    MdGridViewState gridOf(WidgetTester tester) =>
        tester.state<MdGridViewState>(page);
    double cellOf(WidgetTester tester) =>
        mdGridUnder(tester, page).cellSize.height;
    List<MdFrame> framesOf(WidgetTester tester) =>
        tester.widget<MdGridView>(page).frames;

    /// How far down the page the first line of its [entry]th stands.
    double lineOf(WidgetTester tester, int entry) {
      final start = framesOf(tester)[entry].start;
      return gridOf(tester).linesBetween(start, start)!.top;
    }

    /// Where the header ends, from the page's top; 0 with none.
    double headerOf(WidgetTester tester) => rule.evaluate().isEmpty
        ? 0
        : tester.getRect(rule).bottom - tester.getRect(page).top;

    Future<void> frames(WidgetTester tester, [int count = 4]) async {
      for (var i = 0; i < count; i++) {
        await tester.pump();
      }
    }

    /// The page scrolled for its [entry]th to stand [down] points down it.
    Future<void> scrollTo(WidgetTester tester, int entry, double down) async {
      final grid = gridOf(tester);
      grid.count(framesOf(tester)[entry].start);
      await tester.pump(Duration.zero);
      final position = scrolled(tester);
      position.jumpTo(position.pixels + lineOf(tester, entry) - down);
      await frames(tester);
    }

    /// [flashTime] run to its end, no timer left behind.
    Future<void> dark(WidgetTester tester) =>
        tester.pump(MdGridViewState.flashTime);

    testWidgets('there is none while all is in sight', (tester) async {
      await show(tester, said: two.take(4).toList());
      await frames(tester);
      expect(header(tester), isEmpty);
      expect(rule, findsNothing);
    });

    testWidgets('all said since a prompt after an answer sticks in the order '
        'it came, each with its sign and time', (tester) async {
      await show(tester, said: two);
      // No answer on its way in or out.
      await scrollTo(tester, 70, 3.5 * cellOf(tester));
      expect(header(tester), [
        contains('❯ почини окно'),
        startsWith('◆ Чиню окно'),
        startsWith('◇ читаю окно'),
        startsWith('⏺ окно'),
        startsWith('⏺ окно'),
      ]);
      final times = framesOf(tester);
      expect(header(tester).first, endsWith(times[43].aside!));
      expect(header(tester)[1], endsWith(times[44].aside!));
      // One under another from the page's top, a line each.
      final rows = [
        for (final row in pins.evaluate())
          tester.getRect(find.byWidget(row.widget)),
      ];
      final top = tester.getRect(page).top;
      for (final (index, row) in rows.indexed) {
        expect(row.top, closeTo(top + index * cellOf(tester), 0.01));
      }
      expect(tester.getRect(rule).top, closeTo(rows.last.bottom, 0.01));
    });

    testWidgets('its rows are in the page\'s inks on the panels\' ground, its '
        "rule in the edge's", (tester) async {
      const tasks = (
        line: Color(0xFF3366CC),
        fill: Color(0xFF112244),
        words: Color(0xFFDDEEFF),
      );
      const colours = (
        line: Color(0xFFCC6633),
        fill: Color(0xFF442211),
        words: Color(0xFFFFEEDD),
      );
      const edge = Color(0xFF336699);
      await show(tester, said: two, tasks: tasks, colours: colours, edge: edge);
      await frames(tester);
      final inks = tester.widget<ConversationPins>(
        find.byType(ConversationPins),
      );
      Color? ink(ConversationPin of) => tester
          .widget<Text>(
            find.descendant(of: pin(of), matching: find.byType(Text)).first,
          )
          .style
          ?.color;
      expect(ink(ConversationPin.prompt), inks.inks.said);
      expect(ink(ConversationPin.task), inks.inks.task);
      expect(ink(ConversationPin.step), inks.inks.step);
      expect(
        ink(ConversationPin.answer),
        consoleTheme(Brightness.light).foreground,
      );
      expect(inks.paint.frameInks, inks.inks, reason: "the page's own");
      for (final kind in ConversationPin.values) {
        expect(
          tester
              .widget<ColoredBox>(
                find
                    .descendant(
                      of: pin(kind),
                      matching: find.byType(ColoredBox),
                    )
                    .first,
              )
              .color,
          panelGround(Brightness.light),
        );
      }
      expect(tester.widget<ColoredBox>(rule).color, edge);
    });

    // «в сводке потерялись ссылки на задачи» (the owner, 2026-12-29).
    testWidgets("a task's number in it is a link, as on the page: a "
        'Command-click opens the task and leaves the page', (tester) async {
      final tasks = _Tasks({614: 'Шапка'});
      await show(
        tester,
        trackerTasks: tasks,
        said: [
          said(task, 'Чиню #614 и #615', 0),
          said(prompt, 'смотри\n#614', 1),
          said(step, 'шаг #614', 2),
          said(answer, 'сделал #614', 3),
          ...answers('ответ', 4),
        ],
      );
      // Under the four rows: the next answer is not in yet.
      await scrollTo(tester, 4, 4.5 * cellOf(tester));

      /// The row's words, and where its [words] stand on the screen.
      (RenderParagraph, Offset) wordsAt(ConversationPin of, String words) {
        final text = tester.renderObject<RenderParagraph>(
          find.descendant(
            of: pin(of),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is RichText &&
                  widget.text.toPlainText().contains(words),
            ),
          ),
        );
        final at = text.text.toPlainText().indexOf(words);
        final box = text
            .getBoxesForSelection(
              TextSelection(baseOffset: at + 1, extentOffset: at + 2),
            )
            .single
            .toRect();
        return (text, text.localToGlobal(box.center));
      }

      Color? inkOf(ConversationPin of, String words) {
        final (text, _) = wordsAt(of, words);
        Color? found;
        text.text.visitChildren((span) {
          if (span is TextSpan && (span.text ?? '').contains(words)) {
            found = span.style?.color;
          }
          return found == null;
        });
        return found;
      }

      Future<void> commandClick(ConversationPin of, String words) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.tapAt(
          wordsAt(of, words).$2,
          kind: PointerDeviceKind.mouse,
        );
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await frames(tester);
      }

      final link = MdPaint(Brightness.light, claudeLinks: true).link.color;
      final was = scrolled(tester).pixels;
      for (final (index, of) in ConversationPin.values.indexed) {
        expect(inkOf(of, '#614'), link, reason: '$of');
        await commandClick(of, '#614');
        expect(tasks.opened, List.filled(index + 1, 614), reason: '$of');
      }
      // One the tracker does not have is words.
      expect(inkOf(ConversationPin.task, '#615'), isNot(link));
      await commandClick(ConversationPin.task, '#615');
      expect(tasks.opened, hasLength(4));
      expect(scrolled(tester).pixels, was);

      // Known at last, it is a link.
      tasks.retitle(615, 'Центр');
      await frames(tester);
      expect(inkOf(ConversationPin.task, '#615'), link);
      await commandClick(ConversationPin.task, '#615');
      expect(tasks.opened.last, 615);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    // «многострочные промпты всегда одной строкой: соединяй их через / как в
    // предыдущем варианте и обрезай» (the owner, 2026-12-29).
    testWidgets('a prompt of many lines stands on one, cut short, and two '
        'prompts at most', (tester) async {
      await show(
        tester,
        said: [
          said(prompt, 'первый', 0),
          said(prompt, 'раз\nдва\n\nтри', 1),
          said(prompt, 'слово\n' * 60, 2),
          ...answers('ответ', 3),
        ],
      );
      await scrollTo(tester, 20, 0);
      final rows = header(tester);
      expect(rows, hasLength(4));
      expect(rows.first, startsWith('❯ раз / два / три '));
      expect(rows[1], startsWith('❯ слово / слово / '));
      for (final row in [
        pin(ConversationPin.prompt, 0),
        pin(ConversationPin.prompt, 1),
      ]) {
        expect(tester.getSize(row).height, closeTo(cellOf(tester), 0.01));
      }
      final long = find.descendant(
        of: pin(ConversationPin.prompt, 1),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is RichText && widget.text.toPlainText().contains('слово'),
        ),
      );
      expect(
        tester.renderObject<RenderParagraph>(long).didExceedMaxLines,
        isTrue,
      );
    });

    testWidgets('an entry comes in as it goes up and leaves as it comes back, '
        'the text under the header moved by the scroll alone', (tester) async {
      await show(tester, said: two);
      await scrollTo(tester, 0, 0);
      expect(header(tester), isEmpty);
      final cell = cellOf(tester);
      final position = scrolled(tester);
      final counts = <int>[];
      for (var step = 0; step < 60; step++) {
        final was = lineOf(tester, 30);
        final from = position.pixels;
        position.jumpTo(from + cell / 3);
        await tester.pump();
        final now = lineOf(tester, 30);
        expect(was - now, closeTo(position.pixels - from, 0.01));
        await tester.pump();
        expect(lineOf(tester, 30), now, reason: 'step $step: the header came');
        counts.add(header(tester).length);
      }
      expect(counts.last, greaterThan(3));
      for (var i = 1; i < counts.length; i++) {
        // The step stands right under its task, and comes in with it.
        expect(counts[i] - counts[i - 1], inInclusiveRange(0, 2));
      }
      position.jumpTo(0);
      await frames(tester);
      expect(header(tester), isEmpty);
    });

    testWidgets('the prompt that starts it anew pushes it out point by point, '
        'the task in force staying', (tester) async {
      await show(tester, said: two);
      final cell = cellOf(tester);
      // The last answer in, its rows whole, the prompt right under them.
      await scrollTo(tester, 43, 5.5 * cell);
      final whole = headerOf(tester);
      expect(header(tester), hasLength(5));
      expect(header(tester)[1], startsWith('◆ Чиню панель'));
      var last = whole;
      for (var down = whole; down > cell + 1; down -= cell / 3) {
        await scrollTo(tester, 43, down);
        final now = headerOf(tester);
        // The prompt's line right under the last row.
        expect(now - ConversationPins.ruleHeight, closeTo(down, 1.01));
        expect(now, lessThanOrEqualTo(last + 0.01));
        last = now;
      }
      await scrollTo(tester, 43, cell - 2);
      expect(header(tester), [
        startsWith('◆ Чиню панель'),
        startsWith('❯ почини окно'),
      ]);
    });

    testWidgets('it is the same whatever the filter leaves of the page', (
      tester,
    ) async {
      // Thirty prompts one after another under a task.
      final many = [
        said(task, 'задача', 0),
        said(step, 'шаг', 1),
        for (var i = 0; i < 40; i++) ...[
          said(prompt, 'вопрос $i', 2 + i),
          said(task, 'задача $i', 2 + i),
        ],
      ];
      for (final (filter, entry) in [
        (HistoryFilter.all, 2 + 2 * 10 + 1),
        (HistoryFilter.prompts, 10),
        (HistoryFilter.tasks, 2 + 10),
      ]) {
        await show(tester, said: many, filter: filter);
        // Its line half gone.
        await scrollTo(tester, entry, -2);
        final rows = header(tester);
        expect(rows, contains(startsWith('❯ вопрос 10')), reason: '$filter');
        expect(rows, contains(startsWith('◆ задача ')), reason: '$filter');
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('a press on a row brings its entry under the header it finds '
        'there, not in it, and lights it up', (tester) async {
      for (final (pressed, entry) in [
        (ConversationPin.prompt, 43),
        (ConversationPin.task, 44),
        (ConversationPin.step, 45),
      ]) {
        await show(tester, said: two);
        await frames(tester);
        final words = two[entry].text;
        await tester.tap(pin(pressed), kind: PointerDeviceKind.mouse);
        await frames(tester, 6);
        expect(
          header(tester),
          isNot(contains(contains(words))),
          reason: '$pressed: not in the header',
        );
        // First under it, or a line on, where the task just over it would
        // else stand half in the header.
        expect(
          lineOf(tester, entry) - headerOf(tester),
          inInclusiveRange(
            -0.01,
            pressed == ConversationPin.step ? cellOf(tester) + 0.01 : 0.01,
          ),
          reason: '$pressed: first under it',
        );
        for (final row in pins.evaluate()) {
          final slot = find.ancestor(
            of: find.byWidget(row.widget),
            matching: find.byType(ClipRect),
          );
          expect(
            tester.getSize(slot.first).height,
            anyOf(closeTo(cellOf(tester), 0.01), lessThan(1.5)),
            reason: '$pressed: no row of it half gone',
          );
        }
        expect(
          mdGridUnder(tester, page).flash?.start,
          framesOf(tester)[entry].start,
        );
        await tester.pumpWidget(const SizedBox());
        await dark(tester);
      }
    });

    testWidgets('from a filter that leaves it out a press opens the entry in '
        '«Всё»', (tester) async {
      final told = <MdRange>[];
      final many = [
        said(task, 'задача', 0),
        for (var i = 0; i < 40; i++) said(prompt, 'вопрос $i', 1 + i),
      ];
      await show(
        tester,
        said: many,
        filter: HistoryFilter.prompts,
        onWhole: told.add,
      );
      await frames(tester);
      await tester.tap(
        pin(ConversationPin.task),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      final whole = conversationPage(many, time: (_) => '').frames;
      expect(told.map((range) => range.start), [whole[0].start]);
      expect(told.single.end, whole[1].start);
    });

    // «Цели» leaves the questions and the answers out: the press opens the
    // question with all of them.
    testWidgets('a picker\'s answers stand in one row, and a press from a '
        'filter opens the question and all of them', (tester) async {
      final told = <MdRange>[];
      final asked = DateTime.utc(2026, 11, 12, 8, 1);
      final many = [
        for (final (index, text) in ['Яблоко', 'Зелёный'].indexed) ...[
          ConversationEntry(
            kind: ConversationEntryKind.question,
            text: '**${['Фрукт', 'Цвет'][index]}**\nКакой?\n- $text — А',
            at: asked,
          ),
          ConversationEntry(kind: prompt, text: text, at: asked),
        ],
        for (var i = 0; i < 40; i++) said(step, 'шаг $i', 10 + i),
      ];
      await show(
        tester,
        said: many,
        filter: HistoryFilter.tasks,
        onWhole: told.add,
      );
      await frames(tester);
      expect(header(tester).first, contains('Фрукт: Яблоко; Цвет: Зелёный'));
      expect(pin(ConversationPin.prompt, 1), findsNothing);
      await tester.tap(
        pin(ConversationPin.prompt),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      final whole = conversationPage(many, time: (_) => '').frames;
      expect(told, hasLength(1));
      expect(told.single.start, whole[0].start);
      expect(told.single.end, greaterThanOrEqualTo(whole[3].start));
    });

    testWidgets('a second press soon after chooses a word and brings nothing; '
        'nor does a drag over the words', (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel(NativeControl.channelName),
        (call) async => call.method == 'doubleClickInterval' ? 0.3 : null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel(NativeControl.channelName),
          null,
        ),
      );
      await show(tester, said: two);
      await frames(tester);
      final from = scrolled(tester).pixels;
      final at = tester.getRect(pin(ConversationPin.task)).centerLeft;
      final words = at + const Offset(60, 0);
      // The first press asks the system how long a double click is.
      await tester.tapAt(words, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(words, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 500));
      await frames(tester);
      expect(scrolled(tester).pixels, from, reason: 'a double click');

      final drag = await tester.startGesture(
        words,
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(40, 0));
      await tester.pump();
      await drag.up();
      await tester.pump(const Duration(milliseconds: 500));
      await frames(tester);
      expect(scrolled(tester).pixels, from, reason: 'a drag');

      // One alone does.
      await tester.pump(const Duration(seconds: 1));
      await tester.tapAt(words, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 500));
      await frames(tester);
      expect(scrolled(tester).pixels, lessThan(from));
      await dark(tester);
    });

    testWidgets('a ⌘-click on a link in it opens the link and brings '
        'nothing', (tester) async {
      await show(
        tester,
        said: [
          said(prompt, 'https://a.b/docs смотри', 0),
          ...answers('ответ', 1),
        ],
      );
      await frames(tester);
      final from = scrolled(tester).pixels;
      opener.opened.clear();
      final row = tester.getRect(pin(ConversationPin.prompt));
      final at = row.centerLeft + const Offset(60, 0);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: at);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await mouse.moveTo(at + const Offset(1, 0));
      await tester.pump();
      await mouse.down(at + const Offset(1, 0));
      await mouse.up();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump(const Duration(milliseconds: 500));
      await frames(tester);
      expect(opener.opened, [Uri.parse('https://a.b/docs')]);
      expect(scrolled(tester).pixels, from);
      await mouse.removePointer();
    });

    testWidgets('words chosen in it stay as the agent says what it does not '
        'hold, and go as its own words change', (tester) async {
      final selection = WordsSelection(onChosen: () {});
      Future<void> say(List<ConversationEntry> all) async {
        await show(
          tester,
          said: all,
          of: AgentSession.fromJson({
            ...agentSessionJson(vendor: 'claude', state: 'activeInferred'),
            'conversation': {'key': 'claude:chosen', 'length': all.length},
          }),
          selection: selection,
        );
        await frames(tester, 6);
      }

      await say(two);
      // At a whole line, as the page stands again with what came.
      await scrollTo(tester, 70, 3 * cellOf(tester));
      final row = tester.getRect(pin(ConversationPin.task));
      final mouse = await tester.startGesture(
        row.centerLeft + Offset(2.2 * cellOf(tester) / 2, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await mouse.moveTo(row.center);
      await tester.pump();
      await mouse.up();
      await mouse.removePointer();
      await frames(tester);
      expect(selection.text, 'Чиню окно');

      final was = header(tester);
      final aside = said(ConversationEntryKind.aside, 'Читаю дальше…', 110);
      await say([...two, aside]);
      expect(framesOf(tester), hasLength(two.length + 1));
      expect(header(tester), was);
      expect(selection.text, 'Чиню окно');

      // Other words in its rows.
      await scrollTo(tester, 20, 3.5 * cellOf(tester));
      expect(header(tester), isNot(was));
      expect(selection.text, isEmpty);
    });

    testWidgets('the wheel and the trackpad over it scroll the page', (
      tester,
    ) async {
      await show(tester, said: two);
      await frames(tester);
      final position = scrolled(tester);
      final over = tester.getCenter(pin(ConversationPin.task));
      var from = position.pixels;
      tester.binding.handlePointerEvent(
        PointerScrollEvent(position: over, scrollDelta: const Offset(0, -40)),
      );
      await frames(tester);
      expect(from - position.pixels, closeTo(40, 0.01), reason: 'the wheel');

      final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
      await pad.panZoomStart(over);
      await pad.panZoomUpdate(over, pan: const Offset(0, 30));
      await tester.pump();
      from = position.pixels;
      await pad.panZoomUpdate(over, pan: const Offset(0, 50));
      await tester.pump();
      expect(from - position.pixels, closeTo(20, 0.01), reason: 'trackpad');
      await pad.panZoomEnd();
      await tester.pumpAndSettle();
    });

    testWidgets('it stands under the find bar', (tester) async {
      await show(tester, said: two);
      await frames(tester);
      final top = tester.getRect(page).top;
      expect(tester.getRect(pins.first).top, closeTo(top, 0.01));
      gridOf(tester).openFind();
      await frames(tester);
      expect(
        tester.getRect(pins.first).top,
        closeTo(tester.getRect(find.byType(MdFindBar)).bottom, 0.01),
      );
    });

    testWidgets('its times are the page\'s, a day before today too', (
      tester,
    ) async {
      final now = DateTime.now();
      final yesterday = DateTime(now.year, now.month, now.day - 1, 12);
      await show(
        tester,
        said: [
          ConversationEntry(kind: prompt, text: 'вопрос', at: yesterday),
          for (var i = 0; i < 40; i++)
            ConversationEntry(kind: answer, text: 'ответ $i', at: yesterday),
        ],
      );
      await frames(tester);
      final aside = framesOf(tester).first.aside!;
      expect(aside, contains('вчера'));
      expect(header(tester), everyElement(endsWith(aside)));
      // In the page's own column of times, to the point.
      final time = tester.getRect(
        find.descendant(of: pins.first, matching: find.text(aside)),
      );
      final grid = mdGridUnder(tester, page);
      final right =
          tester.getRect(page).left +
          (grid.textWidth / grid.cellSize.width).floor() * grid.cellSize.width;
      expect(time.right, closeTo(right, 1));
    });

    testWidgets('Claude Code and codex have it alike', (tester) async {
      for (final vendor in ['claude', 'codex']) {
        final of = AgentSession.fromJson({
          ...agentSessionJson(vendor: vendor, state: 'idleInferred'),
          'conversation': {'key': '$vendor:pins', 'length': two.length},
        });
        await show(tester, said: two, of: of);
        await frames(tester);
        expect(header(tester), hasLength(5), reason: vendor);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('on a low page it takes half at most, the task the last to '
        "go, and at the bottom leaves the agent's state in sight", (
      tester,
    ) async {
      final working = AgentSession.fromJson({
        ...agentSessionJson(vendor: 'claude', state: 'activeInferred'),
        'conversation': {'key': 'claude:low', 'length': two.length},
      });
      await show(tester, said: two);
      final cell = cellOf(tester);
      for (var lines = 3; lines <= 12; lines++) {
        final reason = '$lines lines';
        await tester.pumpWidget(const SizedBox());
        await show(tester, said: two, of: working, height: lines * cell);
        await frames(tester);
        final view = tester.getRect(page);
        final state = tester.getRect(
          find.byKey(const ValueKey('conversation-agent-state')),
        );
        expect(
          state.top - view.top,
          greaterThanOrEqualTo(headerOf(tester) - 0.01),
          reason: reason,
        );
        expect(
          state.bottom,
          lessThanOrEqualTo(view.bottom + 0.01),
          reason: reason,
        );
        // Up among the answers.
        await scrollTo(tester, 70, 0);
        expect(
          headerOf(tester),
          lessThanOrEqualTo(view.height / 2 + 0.01),
          reason: reason,
        );
        expect(
          header(tester),
          // Three lines have no room for it with the find bar open.
          lines == 3 ? isEmpty : contains(startsWith('◆ Чиню окно')),
          reason: reason,
        );
      }
    });

    testWidgets('a press right after a long conversation opens brings its '
        'first entry', (tester) async {
      final long = [
        said(task, 'Чиню панель', 0),
        for (var i = 0; i < 3000; i++) said(answer, 'ответ $i', 1 + i),
      ];
      await show(tester, said: long);
      await frames(tester);
      expect(header(tester).first, startsWith('◆ Чиню панель'));
      await tester.tap(
        pin(ConversationPin.task),
        kind: PointerDeviceKind.mouse,
      );
      await frames(tester, 8);
      expect(lineOf(tester, 0), closeTo(0, 0.01));
      expect(header(tester), isEmpty);
      await tester.pump(Duration.zero);
      await dark(tester);
    });

    group('with the find bar open', () {
      final field = find.byKey(const ValueKey('markdown-find-field'));
      final count = find.byKey(const ValueKey('markdown-find-count'));

      Future<void> search(
        WidgetTester tester,
        String words, {
        Widget? tabs,
        double width = 600,
        List<ConversationEntry>? of,
      }) async {
        await show(tester, said: of ?? two, tabs: tabs, width: width);
        await frames(tester);
        gridOf(tester).openFind();
        await frames(tester);
        await tester.enterText(field, words);
        await frames(tester, 6);
      }

      ScrollPosition under(WidgetTester tester) => tester
          .state<ScrollableState>(
            find.descendant(
              of: find.byKey(const ValueKey('markdown-grid')),
              matching: find.byType(Scrollable),
            ),
          )
          .position;

      testWidgets('the owner scrolls the match shown past the header and '
          'back, and the page is where the scroll took it', (tester) async {
        await search(tester, 'панель 20');
        expect(tester.widget<Text>(count).data, startsWith('1'));
        final position = under(tester);
        for (final by in [4.0, 12.0, 30.0]) {
          for (final way in [1, -1]) {
            var steps = 0;
            for (var gone = 0.0; gone < 240; gone += by) {
              final want = position.pixels + way * by;
              position.jumpTo(want);
              await frames(tester, 3);
              expect(
                position.pixels,
                closeTo(want, 0.01),
                reason: '$by points, way $way, step ${steps++}',
              );
            }
          }
        }
      });

      testWidgets('a match goes out from under the header at once, not point '
          'by point', (tester) async {
        await search(tester, 'нет такого');
        await tester.enterText(field, 'панель 20');
        final stood = <double>{};
        for (var frame = 0; frame < 40; frame++) {
          await tester.pump();
          stood.add(mdGridUnder(tester, page).viewTop);
        }
        expect(stood.length, lessThanOrEqualTo(4), reason: '$stood');
      });

      testWidgets('going on to a match puts it under the header and the '
          'filters', (tester) async {
        for (final tabs in [
          null,
          const SizedBox(key: ValueKey('tabs-over'), width: 560, height: 24),
        ]) {
          await search(tester, 'панель', tabs: tabs);
          for (var match = 0; match < 12; match++) {
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
            await frames(tester, 5);
            final grid = mdGridUnder(tester, page);
            final found = grid.foundShown!;
            final top =
                grid.localToGlobal(Offset.zero).dy +
                grid.mdLayout!.lineNear(found.start) * grid.cellSize.height -
                grid.viewTop;
            final over = tabs == null
                ? rule
                : find.byKey(const ValueKey('tabs-over'));
            if (over.evaluate().isNotEmpty) {
              expect(
                top,
                greaterThanOrEqualTo(tester.getRect(over).bottom - 1.01),
                reason: 'match $match, tabs ${tabs != null}',
              );
            }
            expect(
              top + grid.cellSize.height,
              lessThanOrEqualTo(tester.getRect(page).bottom + 0.01),
              reason: 'match $match',
            );
          }
          await tester.pumpWidget(const SizedBox());
        }
      });
    });
  });
}

/// The tasks a session holds, by their numbers and folders alone.
final class _Held extends ChangeNotifier implements HeldTasks {
  _Held(this.folders);

  @override
  final List<MdTaskFolder> folders;

  @override
  Widget board(BuildContext context, {required EdgeInsets padding}) =>
      const SizedBox.shrink();

  @override
  String get said => '';

  @override
  Future<void>? get foldersPending => null;
}

/// The tasks a session holds, by their numbers and folders: [now] at once,
/// [late] [comes] after the first press asked whether any is coming, as
/// the snapshots of the archived tasks it held before come once the helper
/// laid them out ([HeldTasks.foldersPending]).
final class _LateHeld extends ChangeNotifier implements HeldTasks {
  _LateHeld({this.now = const [], required this.late, required this.comes});

  final List<MdTaskFolder> now;
  final List<MdTaskFolder> late;
  final Duration comes;

  Completer<void>? _told;

  @override
  List<MdTaskFolder> get folders => [
    ...now,
    if (_told?.isCompleted ?? false) ...late,
  ];

  @override
  Future<void>? get foldersPending {
    if (_told case final told?) return told.isCompleted ? null : told.future;
    final told = _told = Completer<void>();
    Timer(comes, () {
      told.complete();
      notifyListeners();
    });
    return told.future;
  }

  @override
  Widget board(BuildContext context, {required EdgeInsets padding}) =>
      const SizedBox.shrink();

  @override
  String get said => '';
}

class _Opener implements LinkOpener {
  /// What it was asked to open, in order.
  final opened = <Uri>[];

  @override
  Future<bool> open(Uri target) async {
    opened.add(target);
    return true;
  }

  @override
  Future<bool> select(String path) async => true;
}

/// A tracker's tasks by number, read or not, that remembers the tabs
/// opened.
final class _Tasks extends ChangeNotifier implements ConversationTasks {
  _Tasks(this._titles, {bool read = true}) : _revision = read ? 1 : null;

  final Map<int, String> _titles;
  int? _revision;
  final opened = <int>[];

  void retitle(int number, String title) {
    _titles[number] = title;
    _revision = (_revision ?? 0) + 1;
    notifyListeners();
  }

  @override
  Object? get revision => _revision;

  @override
  String? titleOf(int number) => _titles[number];

  @override
  List<MdLinkName> names = const [];

  /// The items of other projects opened (task 527).
  final elsewhere = <(String, TrackerRef)>[];

  @override
  void open(TrackerRef item, {String? project}) => switch (item) {
    _ when project != null => elsewhere.add((project, item)),
    TrackerNumber(:final value) => opened.add(value),
    TrackerRoutineKey(:final value) => openedRoutines.add(value),
  };

  /// The routines' keys it has (task 426), and those opened.
  final routines = <String>{};
  final openedRoutines = <String>[];

  @override
  bool knowsRoutine(String key) => routines.contains(key);
}

/// A picture of a pixel, its header's size changed by the cases.
const _png = <int>[
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, //
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4, 0x89, 0x00, 0x00, 0x00, //
  0x0d, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9c, 0x63, 0x00, 0x01, 0x00, 0x00, //
  0x05, 0x00, 0x01, 0x0d, 0x0a, 0x2d, 0xb4, 0x00, 0x00, 0x00, 0x00, 0x49, //
  0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82, //
];
