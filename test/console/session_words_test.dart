import 'dart:async';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/console/console_palette.dart' show panelGround;
import 'package:saqlume/console/drawer_colour.dart' show DrawerColour;
import 'package:saqlume/console/held_plates.dart'
    show
        HeldClosedChip,
        HeldItemSection,
        HeldKeyed,
        HeldLinePlate,
        HeldMeasures,
        HeldTaskPlate,
        heldPlatePaint;
import 'package:saqlume/console/session_heading.dart';
import 'package:saqlume/console/session_words.dart';
import 'package:saqlume/console/words_selection.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/context_window.dart';
import 'package:saqlume/core/model/held_view.dart';
import 'package:saqlume/core/model/routine_task.dart' show RoutineKind;
import 'package:saqlume/core/model/settings.dart' show SectionColourEntry;
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/markdown/md_grid_view.dart' show MdTaskFolder;
import 'package:saqlume/panel/block_arrangement.dart' show CompactBlockKind;
import 'package:saqlume/panel/block_colour.dart'
    show BlockColoursScope, blockPaint;
import 'package:saqlume/panel/blocks/agent_marks.dart' show AgentMark;
import 'package:saqlume/panel/blocks/agents_block.dart'
    show markCalling, markMoving;
import 'package:saqlume/panel/blocks/section_colours.dart';
import 'package:saqlume/panel/blocks/session_sections.dart';
import 'package:saqlume/panel/blocks/vendor_mark.dart';
import 'package:saqlume/panel/card_beside.dart' show cardWidth;
import 'package:saqlume/panel/compact_block.dart';
import 'package:saqlume/panel/hover_card.dart' show AgentHoverCard;
import 'package:saqlume/project/git_watch.dart';
import 'package:saqlume/shared/charts/metric_chart.dart' show MetricChart;
import 'package:saqlume/shared/sign_beside.dart';
import 'package:saqlume/shared/whole_commands.dart';
import 'package:saqlume/tracker/tracker_model.dart'
    show TrackerItem, TrackerStageMark, TrackerStatus, TrackerTypeKey;
import 'package:saqlume/tracker/tracker_pill.dart';
import 'package:saqlume/tracker/tracker_row_parts.dart' show TrackerTypeSign;
import 'package:saqlume/tracker/tracker_stage_pills.dart'
    show TrackerStageCells, TrackerStagePills, trackerStageGap;

import '../support/selected_words.dart';

/// The plates of the tracker's tasks over a session's Conversation, and the
/// session's line of state at the bottom of the centre: its name, then what
/// the owner wants at hand — its state and how long, its folder, its branch
/// with what is not pushed. The owner's word of 2026-11-06, «давай первые
/// три».
void main() {
  late Directory root;
  late String project;
  late String near;
  late Map<String, Map<String, String>> said;

  /// A repository made or taken away, as the window's `GitPresence` tells.
  late ValueNotifier<int> repository;

  setUp(() {
    repository = ValueNotifier(0);
    addTearDown(repository.dispose);
    root = Directory.systemTemp.createTempSync('session_words_test');
    final home = root.resolveSymbolicLinksSync();
    project = '$home/saqlume';
    near = '$project/.claude/worktrees/near';
    Directory('$project/.git').createSync(recursive: true);
    File('$project/.git/HEAD').writeAsStringSync('ref: refs/heads/main\n');
    final admin = '$project/.git/worktrees/near';
    Directory(admin).createSync(recursive: true);
    File('$admin/gitdir').writeAsStringSync('$near/.git\n');
    File('$admin/HEAD').writeAsStringSync('ref: refs/heads/worktree-near\n');
    File('$admin/commondir').writeAsStringSync('../..\n');
    Directory(near).createSync(recursive: true);
    File('$near/.git').writeAsStringSync('gitdir: $admin\n');
    said = {
      'near': {'rev-list base': '0\t2\n', 'rev-list upstream': '!fatal: no'},
      'saqlume': {'rev-list upstream': '1\t10\n'},
    };
  });

  tearDown(() => root.deleteSync(recursive: true));

  GitWatch watch() => GitWatch(
    findGit: () => '/opt/homebrew/bin/git',
    runner: (_) => (arguments, {required folder}) async {
      final name = folder.substring(folder.lastIndexOf('/') + 1);
      final kind = switch (arguments) {
        ['rev-list', ..., final range] when range.startsWith('@{upstream}') =>
          'rev-list upstream',
        ['rev-list', ...] => 'rev-list base',
        [final first, ...] => first,
        [] => '',
      };
      final answer =
          said[name]?[kind] ??
          switch (kind) {
            'status' || 'log' => '',
            _ => '0\t0\n',
          };
      if (answer.startsWith('!')) {
        return ProcessResult(0, 128, '', answer.substring(1));
      }
      return ProcessResult(0, 0, answer, '');
    },
    watch: (_) => const Stream<String>.empty(),
  );

  final now = DateTime.utc(2026, 11, 6, 14, 30);

  AgentSession session(
    String cwd, {
    AgentSessionState state = AgentSessionState.working,
    String? project,
    SessionSummary? summary,
    DateTime? startedAt,
    DateTime? conversationStartedAt,
    String name = 'panel',
    ContextWindow? contextWindow,
    String id = 's1',
    AgentVendor vendor = AgentVendor.claude,
  }) => AgentSession(
    id: id,
    vendor: vendor,
    state: state,
    stateName: state.name,
    cwdBasename: cwd.split('/').last,
    cwd: cwd,
    project: project,
    name: name,
    jobId: 'aaaaaaaa',
    stateSince: now.subtract(const Duration(minutes: 3)),
    startedAt: startedAt,
    conversationStartedAt: conversationStartedAt,
    summary: summary,
    contextWindow: contextWindow,
  );

  Widget both(
    AgentSession session, {
    WordsSelection? selection,
    HeldTasks? held,
  }) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      SessionWordsField(selection: selection, held: held),
      SessionStatusLine(session: session, watch: watch, repository: repository),
    ],
  );

  Future<void> pump(
    WidgetTester tester,
    AgentSession session, {
    SessionHeading? heading,
    SessionSections? sections,
    SessionCardsOf? cards,
    bool low = false,
    WordsSelection? selection,
    HeldTasks? held,
    Locale locale = const Locale('en'),
    Brightness brightness = Brightness.dark,
    double width = 800,
    Map<CompactBlockKind, DrawerColour>? colours,
    bool scrolls = false,
  }) async {
    Widget field = SessionHeadingScope(
      heading: heading ?? SessionHeading.initial,
      child: _maybeCards(
        cards,
        both(session, selection: selection, held: held),
      ),
    );
    if (colours != null) {
      field = BlockColoursScope(
        chosen: colours,
        onChoose: (_, _) {},
        session: null,
        child: field,
      );
    }
    if (scrolls) field = SingleChildScrollView(child: field);
    await withClock(Clock.fixed(now), () async {
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: ThemeData(brightness: brightness),
          home: Material(
            child: Align(
              alignment: low ? Alignment.bottomLeft : Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: SessionSectionsScope(
                  notifier: sections ?? SessionSections(),
                  child: field,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
    });
  }

  /// The words of the line; the state's sign, which stands among them as
  /// a placeholder, is asked apart.
  String heading(WidgetTester tester) => tester
      .widgetList<RichText>(
        find.descendant(
          of: find.byKey(const ValueKey('session-status')),
          matching: find.byType(RichText),
        ),
      )
      .map((text) => text.text.toPlainText().replaceAll('\uFFFC', ''))
      .join();

  testWidgets('the main checkout: its state and time, its folder, its branch '
      'with what is not pushed', (tester) async {
    await pump(tester, session(project));

    expect(
      heading(tester),
      'panel  ·  working 3 min  ·  saqlume  ·  main ↑10 ↓1',
    );
  });

  testWidgets('a worktree: the project, not the worktree, and its own commits '
      'against main', (tester) async {
    await pump(tester, session(near, project: project));

    expect(
      heading(tester),
      'panel  ·  working 3 min  ·  saqlume  ·  worktree-near +2',
    );
  });

  /// The facts the line shows, as read off the screen: those in its one
  /// run. The ones that do not fit go to a second, out of sight, and the
  /// line's words ([heading]) still read them.
  Rect factOn(WidgetTester tester, String words) => tester.getRect(
    find.descendant(
      of: find.byKey(const ValueKey('session-status')),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is RichText && widget.text.toPlainText().contains(words),
      ),
    ),
  );

  /// The owner's word of 2026-11-15, over a line that said the folder and
  /// stopped: «карточка показывает, что ты сейчас работаешь в worktree
  /// xterm2-update. почему это не видно в статусбаре?». The name and the
  /// facts shared the line half and half, however short the name.
  testWidgets('a short name leaves the facts the rest of the line', (
    tester,
  ) async {
    await pump(tester, session(near, project: project));

    final line = tester.getRect(find.byKey(const ValueKey('session-status')));
    expect(factOn(tester, 'worktree-near').top, lessThan(line.bottom));
  });

  testWidgets('a long name takes half the line and ends in an ellipsis', (
    tester,
  ) async {
    await pump(tester, session(near, project: project, name: 'panel ' * 40));

    final line = tester.getRect(find.byKey(const ValueKey('session-status')));
    final name = tester.getRect(
      find.byKey(const ValueKey('session-status-name')),
    );
    expect(name.width, lessThanOrEqualTo(line.width / 2));
    expect(name.width, greaterThan(line.width / 2 - 20));
    expect(factOn(tester, 'working').top, lessThan(line.bottom));
  });

  /// The owner's words of 2026-11-07: «покажи полное время жизни сессии
  /// в заголовке», then «нужно и время от начала беседы». The state's time
  /// says how long it has been at this turn; the conversation of a resumed
  /// session began before its process.
  testWidgets('a session says how long its conversation has gone and its '
      'process lived, after its state', (tester) async {
    await pump(
      tester,
      session(
        project,
        startedAt: now.subtract(const Duration(hours: 14, minutes: 13)),
        conversationStartedAt: now.subtract(
          const Duration(days: 2, hours: 3, minutes: 14),
        ),
      ),
    );

    expect(
      heading(tester),
      'panel  ·  working 3 min  ·  conversation 2 d 3 h  ·  '
      'process 14 h 13 min  ·  saqlume  ·  main ↑10 ↓1',
    );
  });

  /// A conversation begun after its process — /clear, a new one, a first
  /// message a while after the start — wears a quiet ↻ before its time, and
  /// its tip says why: «беседа ↻ 25 мин» (the owner, 2026-11-09).
  testWidgets('a conversation younger than its process is marked', (
    tester,
  ) async {
    await pump(
      tester,
      session(
        project,
        startedAt: now.subtract(const Duration(minutes: 37)),
        conversationStartedAt: now.subtract(const Duration(minutes: 25)),
      ),
    );

    expect(
      heading(tester),
      'panel  ·  working 3 min  ·  conversation ↻ 25 min  ·  '
      'process 37 min  ·  saqlume  ·  main ↑10 ↓1',
    );
    TextSpan? mark;
    for (final shown in tester.widgetList<RichText>(
      find.descendant(
        of: find.byKey(const ValueKey('session-status')),
        matching: find.byType(RichText),
      ),
    )) {
      shown.text.visitChildren((span) {
        if (span is TextSpan && span.text == '↻ ') mark = span;
        return true;
      });
    }
    // In the quiet words of the panels the window's bar stands under.
    final theme = Theme.of(tester.element(find.byType(SessionStatusLine)));
    expect(
      mark?.style?.color,
      quietIn(theme, theme.textTheme.bodySmall, null)!.color,
    );
    final words = AppLocalizations.of(
      tester.element(find.byType(SessionStatusLine)),
    )!;
    expect(
      find.byTooltip(
        '${words.sessionTipConversation}\n'
        '${words.sessionTipConversationLater}',
      ),
      findsOneWidget,
    );
  });

  /// «кнопку настроек убрать. сделать меню по правой кнопке» (the owner,
  /// 2026-11-11): the line has no button of its own — the bar's menu shows
  /// and hides its parts ([WindowStatusBar]); and «после названия сессии
  /// добавь среднюю точку»: a dot after the name, as between the facts.
  testWidgets('the line has no settings button, and a dot after the name', (
    tester,
  ) async {
    await pump(tester, session(project));
    expect(find.byKey(const ValueKey('session-status-settings')), findsNothing);
    expect(find.byType(IconButton), findsNothing);
    expect(
      heading(tester),
      'panel  ·  working 3 min  ·  saqlume  ·  main ↑10 ↓1',
    );
    final name = tester.getRect(
      find.byKey(const ValueKey('session-status-name')),
    );
    final dot = tester.getRect(
      find.byKey(const ValueKey('session-status-first-dot')),
    );
    expect(dot.left, greaterThanOrEqualTo(name.right));
  });

  /// «значок claude в заголовке, кажется, ниже, чем в панели агентов», then
  /// «я хочу, чтобы ты нашёл причину расхождения в вёрстке» (the owner,
  /// 2026-11-07): the name's line is as tall as a row's, and the sign stands
  /// level with its letters as a row sets it ([SignBeside]). On the
  /// ground of the row the owner is working in: «попробуй каким-то образом
  /// выделить название. добавить яркий фон?» (2026-11-09).
  testWidgets('the name stands on the here ground, its sign as on a row', (
    tester,
  ) async {
    await pump(tester, session(project));
    final plate = find.byKey(const ValueKey('session-status-name'));
    // On the window bar's own ground, from the line's left edge, as tall as
    // the line: «название сессии на обычном фоне, но цветом раздела (как
    // названия сессий в карточках)» (the owner, 2026-11-11).
    expect(
      find.descendant(
        of: find.byType(SessionStatusLine),
        matching: find.byType(ColoredBox),
      ),
      findsNothing,
    );
    final block = tester.getRect(plate);
    final line = tester.getRect(find.byType(SessionStatusLine));
    expect(block.left, line.left);
    expect(block.height, SessionStatusLine.height);
    expect(block.width, lessThan(line.width / 2));

    final name = find.descendant(
      of: plate,
      matching: find.byWidgetPredicate(
        (widget) => widget is RichText && widget.text.toPlainText() == 'panel',
      ),
    );
    final text = tester.renderObject<RenderParagraph>(name);
    // A session the block has not placed: the default section's grey.
    expect(text.text.style?.color, defaultSectionPaint.words(Brightness.dark));
    expect(text.text.style?.fontSize, 11);
    expect(
      text.text.style?.height,
      saqlumeTheme.typography.englishLike.bodySmall!.height,
    );
    final vendor = find.descendant(
      of: plate,
      matching: find.byType(VendorMark),
    );
    // Level with the name's letters in the name's own line, as every sign
    // beside words is set: by hand it went a point and a half low, «он снова
    // уехал куда-то вниз» (2026-11-09).
    final beside = tester.widget<SignBeside>(
      find.ancestor(of: vendor, matching: find.byType(SignBeside)),
    );
    // Over the same default style as the name's words.
    expect(
      DefaultTextStyle.of(tester.element(find.byWidget(beside))).style
          .merge(beside.style),
      text.text.style,
    );
    expect(tester.getRect(vendor).width, moreOrLessEquals(12 * 11 / 12));
  });

  /// The line wears the colours of the section its session stands in on the
  /// Agents block: «сделай цвета статуса как раздела в Агентах: цвета
  /// названия сессии как цвета заголовка раздела, фон статуса - как фон
  /// блока раздела и т.д.» (the owner, 2026-11-09).
  testWidgets('the name opens the session\'s card, as its row does', (
    tester,
  ) async {
    // «при наведении на название сессии в статусе открывать карточку как
    // в агентах» (the owner, 2026-11-09).
    await pump(
      tester,
      session(project),
      cards: _Cards(
        (id) => id == 's1'
            ? (
                actions: RowCardActions(
                  (_) => [const Text('a button', key: ValueKey('the-button'))],
                ),
                commonRoot: '',
                finished: false,
                decisions: const [],
                started: null,
              )
            : null,
      ),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(700, 500));
    addTearDown(mouse.removePointer);
    final name = find.byKey(const ValueKey('session-status-name'));
    final card = find.byType(AgentHoverCard);

    // Crossing the name opens nothing: the panel's first card waits too.
    await mouse.moveTo(tester.getCenter(name));
    await tester.pump(const Duration(milliseconds: 100));
    expect(card, findsNothing);
    await mouse.moveTo(const Offset(700, 500));
    await tester.pump(const Duration(milliseconds: 400));
    expect(card, findsNothing);

    // Resting on it does, with the buttons the row hands its card.
    await mouse.moveTo(tester.getCenter(name));
    await tester.pump(const Duration(milliseconds: 300));
    expect(card, findsOneWidget);
    expect(tester.widget<AgentHoverCard>(card).session.id, 's1');
    // With its program's sign before the name: «добавь в карточку значок
    // claude/codex».
    expect(
      tester
          .widget<VendorMark>(
            find.descendant(
              of: find.byKey(const ValueKey('agent-card-mark')),
              matching: find.byType(VendorMark),
            ),
          )
          .vendor,
      AgentVendor.claude,
    );
    expect(find.byKey(const ValueKey('the-button')), findsOneWidget);

    // The pointer goes over onto the card, and it stays.
    await mouse.moveTo(
      tester.getCenter(find.byKey(const ValueKey('session-status-card'))),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(card, findsOneWidget);

    // Off both, it closes.
    await mouse.moveTo(const Offset(700, 500));
    await tester.pump(const Duration(milliseconds: 300));
    expect(card, findsNothing);
  });

  testWidgets('the line wears its session\'s section', (tester) async {
    final sections = SessionSections();
    addTearDown(sections.dispose);
    const green = SectionPaint(hue: SectionHue.green, step: 0, byOwner: true);
    sections.take({'s1': (paint: green, depth: 1)});
    await pump(
      tester,
      session(
        project,
        summary: SessionSummary(
          overall: 'Чиню панель',
          now: 'Крашу поле',
          at: now,
        ),
      ),
      sections: sections,
    );

    final plate = find.byKey(const ValueKey('session-status-name'));
    final name = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: plate,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is RichText && widget.text.toPlainText() == 'panel',
        ),
      ),
    );
    expect(name.text.style?.color, green.words(Brightness.dark));
    expect(
      tester
          .widget<VendorMark>(
            find.descendant(of: plate, matching: find.byType(VendorMark)),
          )
          .color,
      // «значок агента сделай цветным».
      claudeColour,
    );

    // The field wears no section: «цвета у сводки делаем серыми всегда.
    // не используем палитру раздела» (the owner, 2026-11-11).
    expect(
      tester
          .widget<ColoredBox>(find.byKey(const ValueKey('session-words')))
          .color,
      panelGround(Brightness.dark),
    );
    final spans = <String, TextSpan>{};
    for (final shown in tester.widgetList<RichText>(
      find.descendant(
        of: find.byKey(const ValueKey('session-status')),
        matching: find.byType(RichText),
      ),
    )) {
      shown.text.visitChildren((span) {
        if (span is TextSpan && span.text != null) spans[span.text!] = span;
        return true;
      });
    }
    // The quiet words of the panels for all but the state: «тексты
    // в статусе, кроме текущего состояния, сделай тихими», and since
    // 2026-11-11 not the section's: «цвета текста обычные (не из палитры
    // разделов)».
    final bar = Theme.of(tester.element(find.byType(SessionStatusLine)));
    final quiet = quietIn(bar, bar.textTheme.bodySmall, null)?.color;
    expect(quiet, isNot(loudIn(bar, bar.textTheme.bodySmall, null)?.color));
    for (final fact in ['saqlume', 'main ↑10 ↓1']) {
      expect(spans[fact]?.style?.color, quiet, reason: fact);
    }
    expect(
      spans.entries
          .where((entry) => entry.key.startsWith('working'))
          .single
          .value
          .style
          ?.color,
      markMoving(Brightness.dark),
    );

    // A section coloured anew is worn at once.
    const red = SectionPaint(hue: SectionHue.red, step: 0, byOwner: true);
    sections.take({'s1': (paint: red, depth: 0)});
    await tester.pump();
    expect(
      tester
          .renderObject<RenderParagraph>(
            find.descendant(
              of: plate,
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is RichText && widget.text.toPlainText() == 'panel',
              ),
            ),
          )
          .text
          .style
          ?.color,
      red.words(Brightness.dark),
    );
  });

  testWidgets('the heading stands as the owner set it', (tester) async {
    final lived = session(
      project,
      startedAt: now.subtract(const Duration(hours: 14, minutes: 13)),
      conversationStartedAt: now.subtract(
        const Duration(days: 2, hours: 3, minutes: 14),
      ),
    );
    await pump(
      tester,
      lived,
      heading: SessionHeading(
        parts: [
          (part: SessionHeadingPart.branch, shown: true),
          (part: SessionHeadingPart.pushed, shown: true),
          (part: SessionHeadingPart.conversation, shown: true),
          (part: SessionHeadingPart.state, shown: false),
          (part: SessionHeadingPart.process, shown: false),
          (part: SessionHeadingPart.folder, shown: false),
        ],
        exactTimes: true,
      ),
    );
    expect(
      heading(tester),
      'panel  ·  main ↑10 ↓1  ·  conversation 2 d 3 h 14 min',
    );

    // The marks part from the branch when something stands between them.
    await pump(
      tester,
      lived,
      heading: SessionHeading(
        parts: [
          (part: SessionHeadingPart.pushed, shown: true),
          (part: SessionHeadingPart.folder, shown: true),
          (part: SessionHeadingPart.branch, shown: true),
          (part: SessionHeadingPart.state, shown: false),
          (part: SessionHeadingPart.conversation, shown: false),
          (part: SessionHeadingPart.process, shown: false),
        ],
      ),
    );
    expect(heading(tester), 'panel  ·  ↑10 ↓1  ·  saqlume  ·  main');
  });

  /// «дай тултипы значениям заголовка сессии с объяснением: сейчас
  /// непонятно, почему в заголовке два раза saqlume» (the owner,
  /// 2026-11-07): every part says what it is under the pointer, the name
  /// and the folder apart; the branch and its marks, one piece, both.
  testWidgets('every part of the heading says what it is', (tester) async {
    await pump(
      tester,
      session(
        project,
        startedAt: now.subtract(const Duration(hours: 1)),
        conversationStartedAt: now.subtract(const Duration(days: 1)),
      ),
    );
    final words = lookupAppLocalizations(const Locale('en'));

    final tips = tester
        .widgetList<Tooltip>(
          find.descendant(
            of: find.byKey(const ValueKey('session-status')),
            matching: find.byType(Tooltip),
          ),
        )
        .map((tip) => tip.message)
        .toList();

    expect(tips, [
      words.sessionTipState,
      words.sessionTipConversation,
      words.sessionTipProcess,
      words.sessionTipFolder,
      '${words.sessionTipBranch}\n${words.sessionTipPushed}',
    ]);
  });

  /// «контекст к левому списку, в конец. т.к. относится к сессии» (the
  /// owner, 2026-12-07, task 94): the context closes the session's line,
  /// quiet under 75, warm from 75, hot from 90, as the limits are; its tip
  /// says the tokens and the window. Without a number there is no part.
  testWidgets('the context closes the line in the colour of its share', (
    tester,
  ) async {
    final parts = [
      for (final part in SessionHeadingPart.values)
        (
          part: part,
          shown:
              part == SessionHeadingPart.folder ||
              part == SessionHeadingPart.context,
        ),
    ];
    TextSpan? contextSpan() {
      TextSpan? found;
      for (final shown in tester.widgetList<RichText>(
        find.descendant(
          of: find.byKey(const ValueKey('session-status')),
          matching: find.byType(RichText),
        ),
      )) {
        shown.text.visitChildren((span) {
          if (span is TextSpan && (span.text?.startsWith('context') ?? false)) {
            found = span;
          }
          return true;
        });
      }
      return found;
    }

    await pump(tester, session(project), heading: SessionHeading(parts: parts));
    expect(heading(tester), 'panel  ·  saqlume', reason: 'no number, no part');

    Future<void> shown(
      double percent, {
      Brightness brightness = Brightness.dark,
    }) => pump(
      tester,
      session(
        project,
        contextWindow: ContextWindow(
          usedPercentage: percent,
          totalInputTokens: 123000,
          contextWindowSize: 1000000,
        ),
      ),
      heading: SessionHeading(parts: parts),
      brightness: brightness,
    );
    await shown(41.4);
    expect(heading(tester), 'panel  ·  saqlume  ·  context 41%');
    final quiet = contextSpan()?.style?.color;
    expect(quiet, isNotNull);
    // A card under a resting pointer, not a tooltip: the tokens of the
    // window, and about where Claude Code compacts: 123K at 41% is of
    // a window of about 300K.
    final card = find.byKey(const ValueKey('session-status-fact-card'));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(700, 500));
    addTearDown(mouse.removePointer);
    final part = find.textContaining('context 41%', findRichText: true);
    await mouse.moveTo(tester.getCenter(part));
    await tester.pump(const Duration(milliseconds: 300));
    expect(card, findsOneWidget);
    expect(
      find.descendant(of: card, matching: find.text('123K of 1M tokens')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.text('compacts at 300K')),
      findsOneWidget,
    );
    // As wide as what it says, as the limits' card is: «размер карточки
    // сделай плавающим как у карточки лимитов».
    expect(tester.getSize(card).width, lessThan(cardWidth));
    await mouse.moveTo(const Offset(700, 500));
    await tester.pump(const Duration(milliseconds: 300));
    expect(card, findsNothing);

    await shown(74.6);
    expect(heading(tester), endsWith('context 75%'));
    expect(contextSpan()?.style?.color, MetricChart.warmColour);
    await shown(89.4);
    expect(contextSpan()?.style?.color, MetricChart.warmColour);
    await shown(90);
    expect(contextSpan()?.style?.color, MetricChart.hotColour);
    await shown(12);
    expect(contextSpan()?.style?.color, quiet);

    // On a light ground the words' own shades (task 506).
    await shown(74.6, brightness: Brightness.light);
    await tester.pumpAndSettle();
    expect(
      contextSpan()?.style?.color,
      MetricChart.warmWords(Brightness.light),
    );
    await shown(90, brightness: Brightness.light);
    expect(contextSpan()?.style?.color, MetricChart.hotWords(Brightness.light));
  });

  /// What the context's card says, and to whom: VoiceOver reads it with
  /// the words, the compaction only where the numbers show the share is of
  /// the window before it, and no other agent's line has the part. The
  /// card goes when the centre turns to another session under it.
  testWidgets('the context\'s card says what the numbers show, to all', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final words = lookupAppLocalizations(const Locale('en'));
    final parts = [
      for (final part in SessionHeadingPart.values)
        (
          part: part,
          shown:
              part == SessionHeadingPart.folder ||
              part == SessionHeadingPart.context,
        ),
    ];
    const compacting = ContextWindow(
      usedPercentage: 90,
      totalInputTokens: 150000,
      contextWindowSize: 200000,
    );
    // Auto-compact off: 150K of 200K is 75% of the whole window.
    const whole = ContextWindow(
      usedPercentage: 75,
      totalInputTokens: 150000,
      contextWindowSize: 200000,
    );
    Future<void> shown(
      ContextWindow context, {
      String id = 's1',
      AgentVendor vendor = AgentVendor.claude,
    }) => pump(
      tester,
      session(project, contextWindow: context, id: id, vendor: vendor),
      heading: SessionHeading(parts: parts),
    );

    await shown(compacting);
    expect(
      find.bySemanticsLabel(
        'context 90%\n150K of 200K tokens\n'
        '${words.sessionContextCompactsNear('167K')}',
      ),
      findsOneWidget,
      reason: 'VoiceOver reads the card with the words, no pointer needed',
    );

    final card = find.byKey(const ValueKey('session-status-fact-card'));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(700, 500));
    addTearDown(mouse.removePointer);
    final over = tester.getCenter(
      find.textContaining('context 90%', findRichText: true),
    );
    await mouse.moveTo(over);
    await tester.pump(const Duration(milliseconds: 300));
    expect(card, findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('150K of 200K tokens')),
      findsOneWidget,
      reason: 'the open card\'s lines are read once, with the words',
    );

    // Another session in the centre, the pointer where it was. The card
    // goes after the frame, and says nothing in it.
    var builtInTheSwitch = true;
    tester.binding.addPostFrameCallback(
      (_) => builtInTheSwitch = card.evaluate().isNotEmpty,
    );
    await shown(whole, id: 's2');
    expect(tester.takeException(), isNull);
    expect(builtInTheSwitch, isFalse, reason: 'the other session\'s card');
    expect(card, findsNothing, reason: 'the card was the other session\'s');
    await tester.pump(const Duration(milliseconds: 400));
    expect(card, findsNothing, reason: 'a resting pointer opens nothing');
    expect(find.textContaining('compacts'), findsNothing);
    expect(heading(tester), 'panel  ·  saqlume  ·  context 75%');
    expect(
      find.bySemanticsLabel('context 75%\n150K of 200K tokens'),
      findsOneWidget,
      reason: 'of the whole window: nothing compacts',
    );
    // A move within the words opens the new one's.
    await mouse.moveTo(over + const Offset(2, 0));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.descendant(of: card, matching: find.text('150K of 200K tokens')),
      findsOneWidget,
    );
    expect(find.textContaining('compacts'), findsNothing);
    await mouse.moveTo(const Offset(700, 500));
    await tester.pump(const Duration(milliseconds: 300));

    // The name's card the same way.
    final nameCard = find.byKey(const ValueKey('session-status-card'));
    await mouse.moveTo(
      tester.getCenter(find.byKey(const ValueKey('session-status-name'))),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(nameCard, findsOneWidget);
    await shown(whole, id: 's4');
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 400));
    expect(nameCard, findsNothing);
    await mouse.moveTo(const Offset(700, 500));
    await tester.pump(const Duration(milliseconds: 300));

    // Words that come under a resting pointer open nothing until it moves.
    await pump(
      tester,
      session(project, id: 's5'),
      heading: SessionHeading(parts: parts),
    );
    await mouse.moveTo(over);
    await tester.pump(const Duration(milliseconds: 300));
    await shown(compacting, id: 's5');
    await tester.pump(const Duration(milliseconds: 400));
    expect(card, findsNothing, reason: 'the words came, the pointer rested');
    await mouse.moveTo(over + const Offset(2, 0));
    await tester.pump(const Duration(milliseconds: 300));
    expect(card, findsOneWidget);
    await mouse.moveTo(const Offset(700, 500));
    await tester.pump(const Duration(milliseconds: 300));

    // codex's share is its own «Context N% used» (task 197): the same
    // words and card, and no compaction, of which its file says nothing.
    await shown(compacting, id: 's3', vendor: AgentVendor.codex);
    expect(heading(tester), 'panel  ·  saqlume  ·  context 90%');
    expect(
      find.bySemanticsLabel('context 90%\n150K of 200K tokens'),
      findsOneWidget,
      reason: 'codex says no compaction',
    );
    await mouse.moveTo(over);
    await tester.pump(const Duration(milliseconds: 300));
    await mouse.moveTo(over + const Offset(2, 0));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.descendant(of: card, matching: find.text('150K of 200K tokens')),
      findsOneWidget,
    );
    expect(find.textContaining('compacts'), findsNothing);
    await mouse.moveTo(const Offset(700, 500));
    await tester.pump(const Duration(milliseconds: 300));

    await shown(compacting, id: 's6', vendor: AgentVendor.agy);
    expect(heading(tester), 'panel  ·  saqlume', reason: 'agy says none');
    semantics.dispose();
  });

  testWidgets('a session waiting for the owner says so in the calling colour', (
    tester,
  ) async {
    await pump(tester, session(project, state: AgentSessionState.waitingInput));

    TextSpan? stateSpan;
    for (final shown in tester.widgetList<RichText>(
      find.descendant(
        of: find.byKey(const ValueKey('session-status')),
        matching: find.byType(RichText),
      ),
    )) {
      shown.text.visitChildren((span) {
        if (span is TextSpan && (span.text?.contains('3 min') ?? false)) {
          stateSpan = span;
        }
        return true;
      });
    }
    expect(stateSpan?.style?.color, markCalling(Brightness.dark));
  });

  /// «добавь в строку статуса значок состояния сессии (робота/чашку)» (the
  /// owner, 2026-11-09): the sign the session's row wears, before the
  /// state's words, and the crossed robot once he stops watching it.
  testWidgets('the state wears its row\'s sign before its words', (
    tester,
  ) async {
    Finder sign(String key) => find.descendant(
      of: find.byKey(const ValueKey('session-status')),
      matching: find.byKey(Key(key)),
    );
    final mark = find.byKey(const ValueKey('session-status-mark'));
    final sections = SessionSections();
    await pump(tester, session(project), sections: sections);

    expect(sign('working-s1'), findsOneWidget);
    expect(tester.getSize(mark), const Size(16, 12));
    expect(
      tester.getTopLeft(mark).dx,
      greaterThan(
        tester
            .getTopRight(find.byKey(const ValueKey('session-status-name')))
            .dx,
      ),
    );
    expect(heading(tester), startsWith('panel  ·  working 3 min'));

    // Told by the Agents block, the line hears it.
    sections.take(const {}, muted: {'s1'});
    await tester.pump();
    expect(sign('muted-s1'), findsOneWidget);
    expect(sign('working-s1'), findsNothing);

    await pump(
      tester,
      session(project, state: AgentSessionState.waitingInput),
      sections: SessionSections(),
    );
    expect(sign('waiting-s1'), findsOneWidget);
  });

  /// The plates of the tasks held and nothing else: what the session says of
  /// its work and what the owner wrote to it is the page's own header's
  /// since task 614. It stood here till then, with a hint when empty.
  testWidgets('the field has the plates alone, no height with none', (
    tester,
  ) async {
    final field = find.byKey(const ValueKey('session-words'));
    final tasks = _Held(const []);
    addTearDown(tasks.dispose);
    await pump(
      tester,
      session(
        project,
        summary: SessionSummary(overall: 'Чиню панель', at: now),
      ),
      held: tasks,
    );
    expect(tester.getSize(field).height, 0);
    expect(
      find.descendant(of: field, matching: find.byType(RichText)),
      findsNothing,
    );
    // On the side panels' ground: «цвет фона сводки - как у панелей»
    // (2026-11-13).
    expect(
      tester.widget<ColoredBox>(field).color,
      panelGround(Brightness.dark),
    );
    expect(find.byKey(const ValueKey('session-status')), findsOneWidget);
    await pump(tester, session(project));
    expect(tester.getSize(field).height, 0, reason: 'no tracker');
  });

  // Task 363: the card's words ran on, «panelaaaaaaaa~/saqlumeClaude».
  testWidgets("the card of the session's name is copied as it stands, row by "
      'row', (tester) async {
    await pump(
      tester,
      session(
        '~/saqlume',
        summary: SessionSummary(
          overall: 'чиню панель',
          now: 'зову /handoff',
          at: now,
        ),
        startedAt: now.subtract(const Duration(hours: 2)),
        conversationStartedAt: now.subtract(const Duration(hours: 5)),
      ),
      low: true,
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await withClock(Clock.fixed(now), () async {
      await mouse.moveTo(
        tester.getCenter(find.byKey(const ValueKey('session-status-name'))),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        await copiedWhole(tester, find.byType(AgentHoverCard)),
        'panel aaaaaaaa\n'
        '~/saqlume\n'
        'Claude\n'
        'Goal\n'
        'чиню панель\n'
        'Step\n'
        'зову /handoff\n'
        'working since 14:27 3 min\n'
        'conversation since 09:30 5 h\n'
        'process since 12:30 2 h',
      );
    });
    await mouse.moveTo(Offset.zero);
    await tester.pump(const Duration(milliseconds: 300));
  });

  /// «в сводке нужно сделать выделение с автоматическим копированием в
  /// буфер», and then «давай автоматическое копирование уберём, но при Cmd+C
  /// будет копировать из сводки, если там есть выделенное. а при выделении
  /// в консоли будем снимать выделение в сводке, и наоборот» (the owner,
  /// 2026-11-12): the words dragged over are told to the console, which
  /// copies them on Command-C; the labels and the times stay out of them,
  /// and the console keeps the keys.
  group('a selection in the field', () {
    late List<String> copied;
    late WordsSelection selection;
    late int chosen;

    setUp(() {
      copied = [];
      chosen = 0;
      selection = WordsSelection(onChosen: () => chosen++);
    });

    Future<void> drag(WidgetTester tester, Offset from, Offset to) async {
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
      final mouse = await tester.startGesture(
        from,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await mouse.moveTo(Offset.lerp(from, to, 0.5)!);
      await tester.pump();
      await mouse.moveTo(to);
      await tester.pump();
      await mouse.up();
      await tester.pump();
      await mouse.removePointer();
    }

    HeldTask task(String title, {HeldKind kind = HeldKind.task}) => (
      kind: kind,
      type: kind == HeldKind.task ? TrackerTypeKey.feature : null,
      workflow: null,
      number: 80,
      title: title,
      ref: '#80',
      fields: null,
      state: 'in progress',
      pill: (_) => const SizedBox.shrink(),
      lineState: (_) => const SizedBox.shrink(),
      calling: false,
      plainWork: true,
      block: null,
      open: () {},
      onAddress: (_) {},
      routine: false,
      routineKind: RoutineKind.periodic,
      stages: null,
      progress: null,
    );

    /// Drags over the title of the plate.
    Future<void> choose(WidgetTester tester) async {
      final title = tester.getRect(find.byKey(const ValueKey('held-80')));
      await drag(
        tester,
        title.centerLeft + const Offset(1, 0),
        title.centerRight - const Offset(1, 0),
      );
    }

    testWidgets('is told to the console, not copied, the keys staying', (
      tester,
    ) async {
      final tasks = _Held([task('the header')]);
      addTearDown(tasks.dispose);
      await pump(tester, session(project), held: tasks, selection: selection);
      final before = FocusManager.instance.primaryFocus;
      await choose(tester);
      expect(copied, isEmpty, reason: 'Command-C copies, not the release');
      expect(selection.text, 'the header');
      expect(chosen, 1, reason: 'the console lets its own go');
      expect(
        FocusManager.instance.primaryFocus,
        before,
        reason: 'the console keeps the keys',
      );

      // The console chose its own: the field's goes.
      selection.letGo();
      await tester.pump();
      expect(selection.text, isEmpty);
      expect(chosen, 1);
    });

    // Task 614: the page's header has words to choose too, and both are
    // copied by one Command-C.
    testWidgets('in one field lets the other\'s go', (tester) async {
      Widget field(String words) => ChosenWords(
        key: ValueKey(words),
        selection: selection,
        said: words,
        child: Text(words),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Material(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [field('первое'), field('второе')],
            ),
          ),
        ),
      );
      Future<void> over(String words) {
        final at = tester.getRect(find.text(words));
        return drag(
          tester,
          at.centerLeft + const Offset(1, 0),
          at.centerRight - const Offset(1, 0),
        );
      }

      for (final words in ['первое', 'второе', 'первое']) {
        await over(words);
        expect(selection.text, words);
      }
      expect(chosen, 3, reason: 'told each time another field has it');
      expect(selection.copy(), isTrue);
      expect(copied, ['первое']);

      // The one not chosen gone leaves the words chosen.
      await tester.pumpWidget(
        MaterialApp(home: Material(child: field('второе'))),
      );
      expect(selection.text, isEmpty, reason: 'the chosen one went');
      expect(selection.copy(), isFalse);
    });

    /// Task 488: the new field is made before the old one goes.
    testWidgets('goes with the field another took the place of', (
      tester,
    ) async {
      final tasks = _Held([task('the header')]);
      addTearDown(tasks.dispose);
      Widget field(String key) => MaterialApp(
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: KeyedSubtree(
            key: ValueKey(key),
            child: Align(
              alignment: Alignment.topLeft,
              child: SessionWordsField(selection: selection, held: tasks),
            ),
          ),
        ),
      );
      await tester.pumpWidget(field('one'));
      await tester.pump();
      await choose(tester);
      expect(selection.text, 'the header');

      await tester.pumpWidget(field('two'));
      await tester.pump();
      expect(selection.text, isEmpty);
    });

    /// A task taken, renamed or let go changes the field's words: the words
    /// chosen go with the selection, and Command-C in the console copies
    /// none it cannot see (the owner's task 80, 2026-12-04).
    testWidgets('goes as a task is renamed and let go, stays with the same', (
      tester,
    ) async {
      final tasks = _Held([task('the header')]);
      addTearDown(tasks.dispose);
      await pump(tester, session(project), held: tasks, selection: selection);
      await choose(tester);
      tasks.tasks = [task('the header')];
      await tester.pump();
      await tester.pump();
      expect(selection.text, 'the header', reason: 'the same words');

      tasks.tasks = [task('the header, renamed')];
      await tester.pump();
      await tester.pump();
      expect(selection.text, isEmpty, reason: 'renamed');

      await choose(tester);
      expect(selection.text, 'the header, renamed');
      tasks.tasks = [];
      await tester.pump();
      await tester.pump();
      expect(selection.text, isEmpty, reason: 'let go');
    });

    /// The words of an epic's section are not all of the tasks held: another
    /// session renames and closes the others (the review of the design of
    /// task 567, finding 2).
    testWidgets("goes as a task of the epic's another session holds is "
        'renamed', (tester) async {
      final tasks = _Held([task('the header')])..more = '208 another';
      addTearDown(tasks.dispose);
      await pump(tester, session(project), selection: selection, held: tasks);
      await choose(tester);
      expect(selection.text, 'the header');
      tasks.more = '208 another, renamed';
      await tester.pump();
      await tester.pump();
      expect(selection.text, isEmpty);
    });
  });

  /// A way to go on with a command breaks before it, never after its
  /// slash (review of task 257, finding 5), and is sent as written.
  testWidgets('a way to go on keeps its command whole, sent as written', (
    tester,
  ) async {
    final sent = <String>[];
    final box = find.byKey(const ValueKey('session-words-suggestion-0'));
    var seen = 0;
    // From where the command fits a line: narrower, any word breaks.
    for (var width = 100.0; width < 240; width += 2) {
      await tester.pumpWidget(
        MaterialApp(
          home: Material(
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: SessionSuggestions(
                  const ['закрой сессию /handoff'],
                  style: const TextStyle(fontSize: 10),
                  onPressed: (text, {required send}) => sent.add(text),
                ),
              ),
            ),
          ),
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      );
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: box, matching: find.byType(RichText)),
      );
      final text = paragraph.text.toPlainText();
      final command = RegExp('/[$breakBefore$wordJoiner]*handoff')
          .firstMatch(text)!;
      double top(int unit) => paragraph
          .getBoxesForSelection(
            TextSelection(baseOffset: unit, extentOffset: unit + 1),
          )
          .first
          .top;
      if (top(0) != top(text.length - 1)) seen++;
      expect(
        top(command.end - 1),
        top(command.start),
        reason: '$width wide: $text',
      );
    }
    expect(seen, greaterThan(5), reason: 'it wraps');
    await tester.tap(box);
    await tester.pump();
    expect(sent, ['закрой сессию /handoff']);
  });

  /// The tracker's items a session holds, at the top of its Conversation,
  /// drawn as the panel draws them: «этапы — плашками, как состояние на
  /// панели; кнопка, сворачивающая и разворачивающая шапку» (the owner's
  /// task 237, 2026-12-09), three views for the two. Before, a line of the
  /// console's each, in the palette's sky (tasks 80 and 115).
  group('a task the session holds', () {
    late List<String> opened;
    setUp(() {
      opened = [];
      _epicOf.clear();
    });

    const cycle = [
      TrackerStageMark(id: 'requirements', name: 'Requirements'),
      TrackerStageMark(id: 'design', name: 'Design'),
      TrackerStageMark(id: 'plan', name: 'Plan'),
      TrackerStageMark(id: 'build', name: 'Build'),
      TrackerStageMark(id: 'review', name: 'Review'),
      TrackerStageMark(id: 'check', name: 'Check'),
    ];
    const epicCycle = [
      TrackerStageMark(id: 'plan', name: 'Plan'),
      TrackerStageMark(id: 'work', name: 'Work'),
      TrackerStageMark(id: 'wrap-up', name: 'Wrap-up'),
    ];

    /// The cycles above, their stage now named longer than a line of the
    /// narrowest centre holds: a workflow's names may be of any length.
    const longCycle = [
      TrackerStageMark(id: 'requirements', name: 'Requirements'),
      TrackerStageMark(id: 'design', name: 'Design'),
      TrackerStageMark(id: 'plan', name: 'Plan'),
      TrackerStageMark(
        id: 'build',
        name: 'Согласование с заказчиком и всей командой выпуска',
      ),
      TrackerStageMark(id: 'review', name: 'Review'),
      TrackerStageMark(id: 'check', name: 'Check'),
    ];
    const longEpicCycle = [
      TrackerStageMark(id: 'plan', name: 'Plan'),
      TrackerStageMark(
        id: 'work',
        name: 'Acceptance of the whole release by the owner',
      ),
      TrackerStageMark(id: 'wrap-up', name: 'Wrap-up'),
    ];

    /// The item behind a plate's stages, at [stage], the stages before it
    /// entered but [skipped].
    TrackerItem item(
      int number, {
      String stage = 'build',
      List<TrackerStageMark> of = cycle,
      List<String> skipped = const ['plan'],
      bool epic = false,
    }) => TrackerItem(
      number: number,
      folder: '$number-item',
      isEpic: epic,
      epic: null,
      title: 'the item $number',
      status: epic ? null : TrackerStatus.working,
      order: 0,
      created: null,
      closed: null,
      entries: 0,
      images: 0,
      headerBroken: false,
      duplicate: false,
      stage: stage,
      entered: [
        for (final mark in of.takeWhile((mark) => mark.id != stage))
          if (!skipped.contains(mark.id)) mark.id,
      ],
      skipped: skipped,
    );

    HeldStages stagesOf(TrackerItem item, {List<TrackerStageMark>? of}) => (
      cycle: of ?? (item.isEpic ? epicCycle : cycle),
      item: item,
      read: (build) => build(const {}),
    );

    /// A task's plate, an epic's or a release's section ([kind]), with the
    /// panel's pill of [state].
    HeldTask held(
      int number,
      String title, {
      HeldKind kind = HeldKind.task,
      String state = 'IN PROGRESS',
      Color pillColour = const Color(0xFF51906D),
      bool calling = false,
      bool? plainWork,
      TrackerTypeKey? type = TrackerTypeKey.feature,
      CompactBlockKind? block = CompactBlockKind.trackerWorking,
      String? stage = 'build',
      ({int done, int total})? progress,
      int? within,
      Widget? pill,
      List<TrackerStageMark>? of,
    }) {
      if (within == null) {
        _epicOf.remove(number);
      } else {
        _epicOf[number] = within;
      }
      return (
        kind: kind,
        type: kind == HeldKind.task ? type : null,
        workflow: null,
        number: number,
        ref: '#$number',
        fields: null,
        title: title,
        state: state.toLowerCase(),
        pill: (_) =>
            pill ??
            TrackerPill(words: state, colour: pillColour, onPlate: true),
        lineState: (_) => TrackerPill(
          words: state,
          colour: pillColour,
          onPlate: true,
          flush: true,
        ),
        calling: calling,
        plainWork: plainWork ?? state == 'IN PROGRESS',
        block: block,
        open: () => opened.add('#$number'),
        onAddress: (_) {},
        routine: false,
        routineKind: RoutineKind.periodic,
        stages: stage == null
            ? null
            : stagesOf(
                item(
                  number,
                  stage: stage,
                  epic: kind != HeldKind.task,
                  of: of ?? (kind == HeldKind.task ? cycle : epicCycle),
                  skipped: kind == HeldKind.task ? const ['plan'] : const [],
                ),
                of: of,
              ),
        progress: progress,
      );
    }

    Finder key(String key) => find.byKey(ValueKey(key));

    /// The fill of the box [of] keys, or of the first box in it.
    Color? fill(WidgetTester tester, String of) {
      if (tester.widget(key(of)) case DecoratedBox(:final decoration)) {
        return (decoration as BoxDecoration).color;
      }
      final box = tester.widget<Container>(
        find
            .descendant(
              of: key(of),
              matching: find.byType(Container),
              matchRoot: true,
            )
            .first,
      );
      return box.color ?? (box.decoration as BoxDecoration?)?.color;
    }

    /// The colour of the frame drawn over the plate [of] keys, none when it
    /// has no frame over it (task 260).
    Color? frame(WidgetTester tester, String of) {
      final over = switch (tester.widget(key(of))) {
        Container(:final foregroundDecoration) => foregroundDecoration,
        DecoratedBox(
          :final decoration,
          position: DecorationPosition.foreground,
        ) =>
          decoration,
        _ => null,
      };
      return ((over as BoxDecoration?)?.border as Border?)?.top.color;
    }

    String words(WidgetTester tester, String of) {
      final text = tester.widget<Text>(key(of));
      return text.data ?? text.textSpan!.toPlainText();
    }

    /// The epic 207 with six tasks at work in it and a task of no epic, as the mock of the fifth round has them; with [long],
    /// its stage now and its tasks' named at length, as a workflow of the
    /// project's own may name them, and the epic waiting for the owner.
    _Held epicOfSix({bool long = false}) => _Held([
      held(
        207,
        'Conversation and Task rework',
        kind: HeldKind.epic,
        state: long ? 'WAITS FOR YOU' : 'IN PROGRESS',
        calling: long,
        plainWork: !long,
        stage: 'work',
        progress: (done: 9, total: 15),
        of: long ? longEpicCycle : null,
      ),
      for (final number in [237, 238, 195, 213, 209, 223])
        held(
          number,
          'the task $number',
          within: 207,
          of: long ? longCycle : null,
        ),
      held(
        246,
        'check the limits',
        state: 'REVIEW',
        calling: true,
        of: long ? longCycle : null,
      ),
    ]);

    Future<void> show(
      WidgetTester tester,
      _Held tasks, {
      HeldView view = HeldView.full,
      double width = 800,
      SessionSummary? summary,
      Brightness brightness = Brightness.dark,
      Locale locale = const Locale('en'),
      Map<CompactBlockKind, DrawerColour>? colours,
      bool scrolls = false,
    }) async {
      addTearDown(tasks.dispose);
      await pump(
        tester,
        session(
          project,
          summary:
              summary ?? SessionSummary(overall: 'the console field', at: now),
        ),
        held: tasks..view = view,
        width: width,
        brightness: brightness,
        locale: locale,
        colours: colours,
        scrolls: scrolls,
      );
    }

    /// The tasks of [tasks] on the small plates a release and a periodic
    /// task show theirs on, each in the colour of its epic when it is in
    /// one: what the Conversation's third view, gone since task 539, drew.
    Future<void> showLine(
      WidgetTester tester,
      _Held tasks, {
      Brightness brightness = Brightness.dark,
      Map<CompactBlockKind, DrawerColour> colours = const {},
    }) async {
      addTearDown(tasks.dispose);
      final epics = {
        for (final task in tasks.tasks)
          if (task.kind == HeldKind.epic) task.number: task,
      };
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: ThemeData(brightness: brightness),
          home: BlockColoursScope(
            chosen: colours,
            onChoose: (_, _) {},
            session: null,
            child: Material(
              child: Align(
                alignment: Alignment.topLeft,
                child: Builder(
                  builder: (context) => Wrap(
                    key: const ValueKey('held-header'),
                    children: [
                      for (final task in tasks.tasks)
                        if (task.kind == HeldKind.task)
                          HeldLinePlate(
                            (task: task, stages: GlobalKey()),
                            on: switch (epics[_epicOf[task.number]]) {
                              final epic? => heldPlatePaint(
                                context,
                                epic.block,
                                null,
                              ),
                              null => null,
                            },
                          ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    // Task 237, back from its check: the sixth mock, which the owner took
    // («#237 А, проект принимаю»), over the sizes the first build drew.
    group('as the sixth mock draws it', () {
      /// The style the first words of [of] are drawn in: their span's own.
      TextStyle styleOf(WidgetTester tester, Finder of) {
        final text = tester.widget<RichText>(
          find.descendant(of: of, matching: find.byType(RichText)).first,
        );
        var found = text.text.style;
        text.text.visitChildren((span) {
          if (span is! TextSpan || span.text == null) return true;
          found = span.style ?? found;
          return false;
        });
        return found!;
      }

      /// Where the sign of task [n]'s kind stands on its plate.
      Rect signOf(WidgetTester tester, int n) => tester.getRect(
        find.descendant(
          of: key('held-$n-plate'),
          matching: find.byType(TrackerTypeSign),
        ),
      );

      // None under it till «под плашкой задачи/эпика не хватает воздуха»,
      // then «сделай как сверху» (the owner, 2026-12-29).
      testWidgets("four points round an epic's header and a task's plate, "
          'under them too', (tester) async {
        for (final (tasks, plate) in [
          (epicOfSix(), 'held-header'),
          (_Held([held(80, 'the header')]), 'held-80-plate'),
        ]) {
          await show(tester, tasks);
          final field = tester.getRect(key('session-words'));
          final header = tester.getRect(key(plate));
          expect(header.left - field.left, 4, reason: plate);
          expect(field.right - header.right, 4, reason: plate);
          expect(header.top - field.top, 4, reason: plate);
          expect(field.bottom - header.bottom, 4, reason: plate);
        }
      });

      testWidgets("a plate's number and title at 13 points, the number "
          'bold, with no spacing', (tester) async {
        await show(tester, epicOfSix());
        final title = styleOf(tester, key('held-237'));
        expect(title.fontSize, 13);
        expect(title.letterSpacing ?? 0, 0);
        expect(title.height, isNull);
        final number = styleOf(tester, key('held-237-number'));
        expect(number.fontSize, 13);
        expect(number.fontWeight, FontWeight.w700);
        expect(number.letterSpacing ?? 0, 0);
      });

      testWidgets("an epic's number and title at 13.5 points on its band", (
        tester,
      ) async {
        await show(tester, epicOfSix());
        final band = styleOf(tester, key('held-207'));
        expect(band.fontSize, 13.5);
        expect(band.letterSpacing ?? 0, 0);
        final number = styleOf(tester, key('held-207-number'));
        expect(number.fontSize, 13.5);
        expect(number.fontWeight, FontWeight.w700);
      });

      testWidgets('the stages at 11.5 points with no spacing', (tester) async {
        await show(tester, epicOfSix());
        final pill = styleOf(tester, key('held-237-stage-check'));
        expect(pill.fontSize, 11.5);
        expect(pill.letterSpacing ?? 0, 0);
        expect(pill.height, 1.25);
      });

      testWidgets('in the compact view the stage now after the cells at 12 '
          'points', (tester) async {
        await show(tester, epicOfSix(), view: HeldView.compact);
        final now = styleOf(tester, key('held-237-cell-now'));
        expect(now.fontSize, 12);
        expect(now.fontWeight, FontWeight.w600);
        expect(now.letterSpacing ?? 0, 0);
      });

      testWidgets('in the compact view a cell 10 wide and 11 high', (
        tester,
      ) async {
        await show(tester, epicOfSix(), view: HeldView.compact);
        expect(tester.getSize(key('held-237-cell-check')), const Size(10, 11));
      });

      testWidgets('in a line the stage at 12 points, the number at 13 and '
          'bold', (tester) async {
        await showLine(tester, epicOfSix());
        final stage = styleOf(tester, key('held-237-line-stage'));
        expect(stage.fontSize, 12);
        expect(stage.fontWeight, FontWeight.w600);
        expect(stage.letterSpacing ?? 0, 0);
        final number = styleOf(tester, key('held-237-number'));
        expect(number.fontSize, 13);
        expect(number.fontWeight, FontWeight.w700);
      });

      testWidgets("an epic's band 26 points high in every view, its title in "
          'the middle of it', (tester) async {
        for (final view in const [HeldView.full, HeldView.compact]) {
          await show(tester, epicOfSix(), view: view);
          final band = tester.getRect(key('held-207-band'));
          expect(band.height, 26, reason: '$view');
          expect(
            tester.getCenter(key('held-207')).dy,
            moreOrLessEquals(band.center.dy, epsilon: 0.5),
            reason: '$view',
          );
        }
      });

      testWidgets("an epic's progress four points thick", (tester) async {
        await show(tester, epicOfSix());
        expect(tester.getSize(key('held-207-progress')), const Size(40, 4));
        final done = tester.getRect(
          find
              .descendant(
                of: key('held-207-progress'),
                matching: find.byType(DecoratedBox),
              )
              .last,
        );
        expect(done.width, moreOrLessEquals(40 * 9 / 15));
        expect(done.height, 4);
      });

      testWidgets("a plate's room in the full view: 4 at the left, 3 over, 5 "
          'at the right and under', (tester) async {
        await show(tester, epicOfSix());
        final plate = tester.getRect(key('held-237-plate'));
        final number = tester.getRect(key('held-237-number'));
        expect(number.top - plate.top, 3);
        expect(plate.right - tester.getRect(key('held-237-state')).right, 5);
        expect(plate.bottom - tester.getRect(key('held-237-stages')).bottom, 5);
        expect(signOf(tester, 237).left - plate.left, 4);
      });

      testWidgets("a plate's room in the compact view: 4 at the left, 3 over "
          'and under, 5 at the right', (tester) async {
        await show(tester, epicOfSix(), view: HeldView.compact);
        final plate = tester.getRect(key('held-246-plate'));
        final sign = signOf(tester, 246);
        expect(sign.top - plate.top, 3);
        expect(sign.left - plate.left, 4);
        expect(plate.right - tester.getRect(key('held-246-state')).right, 5);
        // Three points under the lowest of its first line.
        final lowest = [
          sign.bottom,
          tester.getRect(key('held-246')).bottom,
          tester.getRect(key('held-246-cells')).bottom,
          tester.getRect(key('held-246-state')).bottom,
        ].reduce((a, b) => a > b ? a : b);
        expect(plate.bottom - lowest, 3);
      });

      testWidgets("a task's sign in a cell of 16, three points from its "
          'number', (tester) async {
        await show(tester, epicOfSix());
        final sign = signOf(tester, 237);
        expect(sign.size, const Size(16, 16));
        expect(tester.getRect(key('held-237-number')).left - sign.right, 3);
      });

      testWidgets("the state's pill two points under the top of a plate's "
          'first line, in the full view and the compact one', (tester) async {
        for (final (view, n) in [
          (HeldView.full, 237),
          (HeldView.compact, 246),
        ]) {
          await show(tester, epicOfSix(), view: view);
          final plate = tester.getRect(key('held-$n-plate'));
          final state = tester.getRect(key('held-$n-state'));
          // The plate's three points over its first line, then two.
          expect(state.top - plate.top, 3 + 2, reason: '$view');
        }
      });
    });

    testWidgets('stands on a plate each, its state on the right', (
      tester,
    ) async {
      await show(
        tester,
        _Held([
          held(80, 'the header', state: 'WAITS FOR YOU', calling: true),
          held(81, 'the next'),
        ]),
      );
      expect(words(tester, 'held-80'), 'the header');
      expect(words(tester, 'held-80-number'), '#80');
      final pill = tester.widget<TrackerPill>(
        find.descendant(
          of: key('held-80-state'),
          matching: find.byType(TrackerPill),
        ),
      );
      expect(pill.words, 'WAITS FOR YOU');
      expect(pill.onPlate, isTrue);
      // The second plate under the first, the state at the plate's right.
      expect(
        tester.getTopLeft(key('held-81-plate')).dy,
        tester.getBottomLeft(key('held-80-plate')).dy + HeldMeasures.gap,
      );
      expect(
        tester.getTopRight(key('held-80-state')).dx,
        tester.getTopRight(key('held-80-plate')).dx - 5,
      );
    });

    // Task 237, new case 2: «у каждого этапа своя плашка с его названием»
    // (requirement 1 of the second round).
    testWidgets('in the full view each stage is a pill of its own, no «›» '
        'between them', (tester) async {
      await show(
        tester,
        _Held([
          held(207, 'the epic', kind: HeldKind.epic, stage: 'work'),
          held(80, 'the header', within: 207),
          held(81, 'the next', stage: 'review'),
        ]),
      );
      for (final (number, of) in [(80, cycle), (81, cycle), (207, epicCycle)]) {
        for (final stage in of) {
          final pill = key('held-$number-stage-${stage.id}');
          expect(pill, findsOneWidget, reason: '#$number ${stage.id}');
          expect(
            find.descendant(
              of: pill,
              matching: find.textContaining(stage.name),
            ),
            findsOneWidget,
            reason: '#$number ${stage.id}',
          );
        }
      }
      expect(find.textContaining('›'), findsNothing);
      // Under the title, in the plate.
      expect(
        tester.getTopLeft(key('held-80-stage-requirements')).dy,
        greaterThan(tester.getBottomLeft(key('held-80')).dy),
      );
      expect(
        find.descendant(
          of: key('held-80-plate'),
          matching: key('held-80-stage-requirements'),
        ),
        findsOneWidget,
      );
    });

    // Task 237, new case 13: «зазор по горизонтали и по вертикали один —
    // 4 точки» (the owner, 2026-12-09 16:08).
    testWidgets('pills that wrap stand as far apart between lines as along '
        'one', (tester) async {
      await show(tester, _Held([held(80, 'the header')]), width: 300);
      final rects = [
        for (final stage in cycle)
          tester.getRect(key('held-80-stage-${stage.id}')),
      ];
      final lines = {for (final rect in rects) rect.top}.toList()..sort();
      expect(lines.length, greaterThan(1), reason: 'they wrap at 300');
      for (var index = 1; index < rects.length; index++) {
        final (before, rect) = (rects[index - 1], rects[index]);
        if (rect.top == before.top) {
          expect(rect.left - before.right, trackerStageGap, reason: '$index');
        } else {
          expect(rect.top - before.bottom, trackerStageGap, reason: '$index');
        }
      }
      expect(trackerStageGap, 4);
    });

    // Task 237, new case 9: «в работе» says nothing the compact view
    // needs; what calls or stops does.
    testWidgets('in the compact view a pill only when it says more than '
        'that the task is at work', (tester) async {
      await show(
        tester,
        _Held([
          held(80, 'at work'),
          held(81, 'waits', state: 'WAITS FOR YOU', calling: true),
          held(82, 'returned', state: 'RETURNED'),
          held(83, 'accepted', state: 'ACCEPTED'),
        ]),
        view: HeldView.compact,
      );
      expect(key('held-80-state'), findsNothing);
      for (final number in [81, 82, 83]) {
        expect(key('held-$number-state'), findsOneWidget, reason: '#$number');
      }
      expect(find.text('IN PROGRESS'), findsNothing);
      expect(find.text('WAITS FOR YOU'), findsOneWidget);
      expect(find.text('RETURNED'), findsOneWidget);
      // The stages as cells after the title, the stage now named.
      expect(key('held-80-cells'), findsOneWidget);
      expect(key('held-80-stage-build'), findsNothing);
      expect(words(tester, 'held-80-cell-now'), startsWith('Build'));
      expect(
        tester.getTopLeft(key('held-80-cells')).dx,
        greaterThan(tester.getTopRight(key('held-80')).dx),
      );
      // In the full view, each has its pill.
      await show(tester, _Held([held(80, 'at work')]));
      expect(key('held-80-state'), findsOneWidget);
    });

    // Task 567: as on «In progress», which draws them too.
    testWidgets("an epic's band and a release's have their pill at work and "
        'waiting, and their sign', (tester) async {
      for (final view in const [HeldView.full, HeldView.compact]) {
        await show(
          tester,
          _Held([
            held(207, 'the epic', kind: HeldKind.epic, stage: 'work'),
            held(10, '0.10', kind: HeldKind.release, stage: 'work'),
          ]),
          view: view,
        );
        expect(key('held-207-state'), findsOneWidget, reason: '$view');
        expect(key('held-207-band-sign'), findsOneWidget, reason: '$view');
        expect(key('held-10-section'), findsOneWidget, reason: '$view');
        expect(key('held-10-state'), findsOneWidget, reason: '$view');
        expect(key('held-10-band-sign'), findsOneWidget, reason: '$view');
        await show(
          tester,
          _Held([
            held(
              207,
              'the epic',
              kind: HeldKind.epic,
              stage: 'work',
              state: 'WAITS FOR YOU',
              calling: true,
            ),
          ]),
          view: view,
        );
        expect(
          find.descendant(
            of: key('held-207-band'),
            matching: key('held-207-state'),
          ),
          findsOneWidget,
          reason: '$view',
        );
      }
    });

    // Task 237, new case 11: «в виде 3 у плашек задач между плашкой этапа
    // и плашкой самой задачи убери паддинг» (the owner, 2026-12-09 20:50).
    testWidgets('in a line the stage stands flush in its plate, the plate '
        'naming it', (tester) async {
      await showLine(tester, _Held([held(80, 'the header', stage: 'review')]));
      final plate = tester.getRect(key('held-80-line'));
      // Its fill itself, not the box round it.
      final stage = tester.getRect(
        find
            .descendant(
              of: key('held-80-line-stage'),
              matching: find.byType(ColoredBox),
            )
            .first,
      );
      expect(stage.right, plate.right);
      expect(stage.top, plate.top);
      expect(stage.bottom, plate.bottom);
      expect(stage.left, greaterThan(plate.left));
      expect(
        find.descendant(
          of: key('held-80-line-stage'),
          matching: find.text('Review'),
        ),
        findsOneWidget,
      );
      // On its number alone: over the stage its card opens, and nothing
      // beside it (the review of task 539, finding 4).
      final tip = find.ancestor(
        of: key('held-80-number'),
        matching: find.byType(Tooltip),
      );
      expect(tester.widget<Tooltip>(tip).message, '#80 the header');
      expect(
        find.ancestor(
          of: key('held-80-line-stage'),
          matching: find.byType(Tooltip),
        ),
        findsNothing,
      );

      await tester.tapAt(plate.center, kind: PointerDeviceKind.mouse);
      expect(opened, ['#80']);
    });

    // Task 237, new case 14: the plates wear their blocks' colours, as the
    // tabs and the panel do (task 238), grey with none chosen.
    testWidgets("the plates wear their blocks' colours", (tester) async {
      Future<void> look(Map<CompactBlockKind, DrawerColour>? colours) => show(
        tester,
        _Held([
          held(207, 'the epic', kind: HeldKind.epic, stage: 'work'),
          held(80, 'the header', within: 207),
          held(81, 'of no epic'),
        ]),
        colours: colours,
      );
      await look({
        CompactBlockKind.trackerWorking: const DrawerColour.hue(
          SectionHue.violet,
        ),
      });
      final theme = Theme.of(tester.element(key('held-header')));
      final brightness = theme.brightness;
      final violet = const SectionPaint(
        hue: SectionHue.violet,
        step: 0,
        byOwner: true,
      ).colour(brightness);
      // In its epic of the same block a section inside another, in the
      // epic's colour a step on (task 260).
      final inside = const SectionPaint(
        hue: SectionHue.violet,
        step: 0,
        byOwner: true,
      ).nested.colour(brightness);
      expect(
        fill(tester, 'held-80-plate'),
        tintedGround(theme, inside, depth: 1),
      );
      expect(frame(tester, 'held-80-plate'), tintedOutline(inside));
      expect(fill(tester, 'held-81-plate'), tintedGround(theme, violet));
      expect(fill(tester, 'held-207-band'), headingBand(theme, violet));
      expect(
        tester.widget<DecoratedBox>(key('held-207-section')).decoration,
        isA<BoxDecoration>().having(
          (box) => box.color,
          'color',
          tintedGround(theme, violet),
        ),
      );
      await look(null);
      final grey = defaultSectionPaint.colour(brightness);
      final greyInside = defaultSectionPaint.nested.colour(brightness);
      expect(
        fill(tester, 'held-80-plate'),
        tintedGround(theme, greyInside, depth: 1),
      );
      expect(frame(tester, 'held-80-plate'), tintedOutline(greyInside));
      expect(fill(tester, 'held-207-band'), headingBand(theme, grey));
    });

    // Task 260: a task the session holds in its epic is drawn as the Agents
    // block draws a section inside another — «сделай фон задач как у
    // вложенных разделов в агентах», «и цвет контура тоже» (the owner,
    // 2026-12-10 16:59): its own ground a step stronger, a line at half its
    // colour, a section's corners; one of no epic as a section at the top.
    // Its words as a row's on a section's ground there, «цвета текста нужно
    // везде поправить по тому же принципу, как в агентах» (17:00). The epic
    // in the Releases' teal, its task in the Working violet, so that the two
    // differ.
    group('a task in its epic is a section inside another', () {
      final colours = {
        CompactBlockKind.trackerWorking: const DrawerColour.hue(
          SectionHue.violet,
        ),
        CompactBlockKind.trackerReleases: const DrawerColour.hue(
          SectionHue.teal,
        ),
      };
      _Held epicAndOne() => _Held([
        held(
          207,
          'the epic',
          kind: HeldKind.epic,
          stage: 'work',
          block: CompactBlockKind.trackerReleases,
        ),
        held(80, 'the plate', within: 207),
        held(81, 'the plate'),
      ]);
      Color hue(SectionHue hue, Brightness brightness) =>
          SectionPaint(hue: hue, step: 0, byOwner: true).colour(brightness);

      /// The line round the box [of] keys: over a plate, or round the
      /// line's ground.
      BoxDecoration? lineOf(WidgetTester tester, String of) =>
          switch (tester.widget(key(of))) {
            Container(:final foregroundDecoration) => foregroundDecoration,
            DecoratedBox(:final decoration) => decoration,
            _ => null,
          } as BoxDecoration?;

      /// The line round a section inside another in the Agents block, in
      /// [tint], as [CompactBlock] draws it.
      Border sectionLine(Color tint) => Border.all(color: tintedOutline(tint));
      // The corners of a section in the Agents block.
      const sectionCorners = BorderRadius.all(Radius.circular(6));

      /// The colour of the words [of] keys.
      Color? wordsColour(WidgetTester tester, String of) =>
          tester.widget<Text>(key(of)).style?.color;

      for (final brightness in Brightness.values) {
        for (final view in [HeldView.full, HeldView.compact]) {
          testWidgets('in the ${view.name} view, ${brightness.name}', (
            tester,
          ) async {
            await show(
              tester,
              epicAndOne(),
              view: view,
              brightness: brightness,
              colours: colours,
            );
            final theme = Theme.of(tester.element(key('held-header')));
            expect(theme.brightness, brightness);
            final violet = hue(SectionHue.violet, brightness);
            // In its epic, a section one in.
            expect(
              fill(tester, 'held-80-plate'),
              tintedGround(theme, violet, depth: 1),
            );
            final line = lineOf(tester, 'held-80-plate')!;
            expect(line.border, sectionLine(violet));
            expect(line.borderRadius, sectionCorners);
            // Of no epic, a section at the top, as it was.
            expect(fill(tester, 'held-81-plate'), tintedGround(theme, violet));
            expect(lineOf(tester, 'held-81-plate'), isNull);
            // Their titles as the name of a row on the ground of a section
            // of their colour; their numbers as its heading.
            final name = loudIn(theme, theme.textTheme.bodySmall, violet)!;
            final words = const SectionPaint(
              hue: SectionHue.violet,
              step: 0,
              byOwner: true,
            ).words(brightness);
            for (final n in [80, 81]) {
              expect(wordsColour(tester, 'held-$n'), name.color);
              expect(wordsColour(tester, 'held-$n-number'), words);
            }
          });

          // The stages read on the plate they stand on.
          testWidgets('its stages on its own ground, in the '
              '${view.name} view, ${brightness.name}', (tester) async {
            await show(
              tester,
              epicAndOne(),
              view: view,
              brightness: brightness,
              colours: colours,
            );
            final theme = Theme.of(tester.element(key('held-header')));
            final violet = hue(SectionHue.violet, brightness);
            final inside = tintedGround(theme, violet, depth: 1);
            Color plateOf(int n) => view == HeldView.full
                ? tester.widget<TrackerStagePills>(key('held-$n-stages')).plate
                : tester.widget<TrackerStageCells>(key('held-$n-cells')).plate;
            expect(plateOf(80), inside);
            expect(plateOf(81), tintedGround(theme, violet));
            final prefix = view == HeldView.full ? 'stage' : 'cell';
            expect(
              fill(tester, 'held-80-$prefix-requirements'),
              Color.alphaBlend(violet.withValues(alpha: 0.3), inside),
            );
          });
        }

        testWidgets('in a line, ${brightness.name}', (tester) async {
          await showLine(
            tester,
            epicAndOne(),
            brightness: brightness,
            colours: colours,
          );
          final theme = Theme.of(tester.element(key('held-header')));
          final violet = hue(SectionHue.violet, brightness);
          // The ground and the line under the number and the stage: the
          // stage covers its part of the line (task 261, turned back from
          // over them on the trial, the owner, 2026-12-11 16:11).
          final inside = lineOf(tester, 'held-80-line-plate')!;
          expect(
            fill(tester, 'held-80-line-plate'),
            tintedGround(theme, violet, depth: 1),
          );
          expect(inside.border, sectionLine(violet));
          expect(inside.borderRadius, sectionCorners);
          expect(
            fill(tester, 'held-81-line-plate'),
            tintedGround(theme, violet),
          );
          expect(lineOf(tester, 'held-81-line-plate')?.border, isNull);
          // The number has no fill over the plate's; the stage stays solid
          // in both.
          Color? numberFill(int n) => tester
              .widget<Container>(
                find
                    .ancestor(
                      of: key('held-$n-number'),
                      matching: find.byType(Container),
                    )
                    .first,
              )
              .color;
          final words = const SectionPaint(
            hue: SectionHue.violet,
            step: 0,
            byOwner: true,
          ).words(brightness);
          for (final n in [80, 81]) {
            expect(numberFill(n), isNull);
            expect(fill(tester, 'held-$n-line-stage'), words);
            expect(wordsColour(tester, 'held-$n-number'), words);
          }
        });
      }

      // Finding 1 of the first review of task 260: a task in an epic of the
      // same block's colour is a section inside the epic's with no colour of
      // its own, and wears the epic's a step on, as the Agents block paints
      // one ([SectionPaint.nested], [paintSections]): its ground, its line,
      // its title, its number and its stages are worked out from it. One of
      // a block of its own colour keeps it, as above.
      for (final brightness in Brightness.values) {
        for (final view in const [HeldView.full, HeldView.compact]) {
          testWidgets('in an epic of its own colour a step on, in the '
              '${view.name} view, ${brightness.name}', (tester) async {
            await show(
              tester,
              _Held([
                held(207, 'the epic', kind: HeldKind.epic, stage: 'work'),
                held(80, 'the plate', within: 207),
                held(81, 'the plate'),
              ]),
              view: view,
              brightness: brightness,
              colours: colours,
            );
            final theme = Theme.of(tester.element(key('held-header')));
            expect(theme.brightness, brightness);
            const epic = SectionPaint(
              hue: SectionHue.violet,
              step: 0,
              byOwner: true,
            );
            final paint = paintSections(
              top: const ['epic'],
              parentOf: const {'task': 'epic'},
              stored: const [
                SectionColourEntry(name: 'epic', colour: 'violet'),
              ],
            )['task']!;
            expect(paint, epic.nested);
            final inside = paint.colour(brightness);
            final violet = epic.colour(brightness);
            expect(inside, isNot(violet));
            final plate = lineOf(tester, 'held-80-plate');
            final ground = tintedGround(theme, inside, depth: 1);
            expect(fill(tester, 'held-80-plate'), ground);
            expect(plate!.border, sectionLine(inside));
            expect(
              wordsColour(tester, 'held-80-number'),
              paint.words(brightness),
            );
            // Of no epic, its block's own, as it was.
            expect(
              wordsColour(tester, 'held-81-number'),
              epic.words(brightness),
            );
            expect(
              wordsColour(tester, 'held-80'),
              loudIn(theme, theme.textTheme.bodySmall, inside)!.color,
            );
            expect(
              view == HeldView.full
                  ? tester
                        .widget<TrackerStagePills>(key('held-80-stages'))
                        .paint
                  : tester
                        .widget<TrackerStageCells>(key('held-80-cells'))
                        .paint,
              paint,
            );
          });
        }
      }

      // The frame stands inside the plate: a plate in its epic is as large
      // as one of no epic with the same words, and holds them where it did.
      testWidgets('as large as a solid plate, in every view', (tester) async {
        for (final view in const [HeldView.full, HeldView.compact]) {
          await show(tester, epicAndOne(), view: view, colours: colours);
          Rect plate(int n) => tester.getRect(key('held-$n-plate'));
          final inside = plate(80);
          final solid = plate(81);
          // A section's four points either side narrow the plate in it.
          expect(inside.height, solid.height, reason: '$view');
          expect(
            inside.width,
            solid.width - 2 * HeldMeasures.gap,
            reason: '$view',
          );
          // The number from the left, the state's pill from the right; the
          // compact view shows no pill of a task plainly at work.
          Rect at(String of) => tester.getRect(key(of));
          expect(
            at('held-80-number').topLeft - inside.topLeft,
            at('held-81-number').topLeft - solid.topLeft,
            reason: '$view',
          );
          if (view == HeldView.full) {
            expect(
              at('held-80-state').topRight - inside.topRight,
              at('held-81-state').topRight - solid.topRight,
            );
            expect(
              inside.bottom - at('held-80-stages').bottom,
              solid.bottom - at('held-81-stages').bottom,
            );
          }
        }
      });

      // Task 261: in a line the line round a plate in its epic goes under
      // its number, its stage and its state, as before the trial, where it
      // was seen over them and turned back — «контуры верни как было» (the
      // owner, 2026-12-11 16:11) — and takes no room; a task with no stage
      // now has its state where the stage stands, flush with the plate,
      // «как работающие, т.е. без отступа между контуром и состоянием»
      // (13:32).
      testWidgets('in a line, its line goes under the stage and the state', (
        tester,
      ) async {
        await showLine(
          tester,
          _Held([
            held(
              207,
              'the epic',
              kind: HeldKind.epic,
              stage: 'work',
              block: CompactBlockKind.trackerReleases,
            ),
            held(80, 'the plate', within: 207),
            held(82, 'no stage', within: 207, stage: null, state: 'OPEN'),
            held(81, 'the plate'),
          ]),
          colours: colours,
        );
        Rect at(String of) => tester.getRect(key(of));
        for (final (n, flush) in [
          (80, 'held-80-line-stage'),
          (82, 'held-82-line-state'),
        ]) {
          final plate = tester.widget<DecoratedBox>(key('held-$n-line-plate'));
          // Under what it holds, not over it.
          expect(plate.position, DecorationPosition.background);
          expect(
            (plate.decoration as BoxDecoration).border,
            isNotNull,
            reason: '#$n',
          );
          final outer = at('held-$n-line-plate');
          final inner = at(flush);
          expect(inner.top, outer.top, reason: '#$n');
          expect(inner.bottom, outer.bottom, reason: '#$n');
          expect(inner.right, outer.right, reason: '#$n');
          expect(
            at('held-$n-number').right,
            lessThanOrEqualTo(inner.left),
            reason: '#$n',
          );
        }
        expect(
          find.descendant(
            of: key('held-82-line-state'),
            matching: find.text('OPEN'),
          ),
          findsOneWidget,
        );
        // As large as the plate of no epic, which has no line.
        expect(at('held-80-line').size, at('held-81-line').size);
      });
    });

    // «он должен меняться в другом»: as on «In progress», whose signs turn
    // nothing (task 567).
    testWidgets("a held task shows its kind's sign, and a press on it opens "
        'the task', (tester) async {
      await show(
        tester,
        _Held([
          held(80, 'the header', type: TrackerTypeKey.bug),
          held(81, 'the old one', type: null),
        ]),
      );
      final bug = key('held-80-type-bug');
      expect(bug, findsOneWidget);
      final brightness = Theme.of(tester.element(bug)).brightness;
      expect(
        tester
            .widget<AgentMark>(
              find.descendant(of: bug, matching: find.byType(AgentMark)),
            )
            .color,
        sectionHueColour(SectionHue.red, brightness),
      );
      // One with no kind yet: the feature's sign, dimmed, as its card has
      // it.
      expect(key('held-81-type-none'), findsOneWidget);
      // At the plate's left, before the number.
      expect(
        tester.getTopRight(bug).dx,
        lessThanOrEqualTo(tester.getTopLeft(key('held-80-number')).dx),
      );

      await tester.tap(bug);
      await tester.pump();
      expect(opened, ['#80']);
    });

    testWidgets("an epic's and a release's section has no sign", (
      tester,
    ) async {
      await show(
        tester,
        _Held([
          held(12, 'the epic', kind: HeldKind.epic, stage: 'work'),
          held(13, 'the release', kind: HeldKind.release, stage: 'work'),
        ]),
      );
      for (final number in [12, 13]) {
        expect(key('held-$number-section'), findsOneWidget);
        expect(
          find.descendant(
            of: key('held-$number-section'),
            matching: find.byType(TrackerTypeSign),
          ),
          findsNothing,
        );
      }
    });

    // Task 237, new case 23: a release is a section as an epic is, with no
    // progress of its own.
    testWidgets('a release is a section with no progress', (tester) async {
      await show(
        tester,
        _Held([
          held(
            12,
            'the epic',
            kind: HeldKind.epic,
            stage: 'work',
            progress: (done: 9, total: 15),
          ),
          held(13, 'the release', kind: HeldKind.release, stage: 'work'),
        ]),
      );
      expect(key('held-12-progress'), findsOneWidget);
      expect(words(tester, 'held-12-count'), '9/15');
      expect(key('held-13-section'), findsOneWidget);
      expect(key('held-13-progress'), findsNothing);
      expect(key('held-13-count'), findsNothing);
      // Its stages too, under its band.
      expect(key('held-13-stage-work'), findsOneWidget);
    });

    testWidgets('a waiting task has no exclamation mark', (tester) async {
      await show(
        tester,
        _Held([held(80, 'the header', state: 'WAITS FOR YOU', calling: true)]),
      );
      expect(find.text('!'), findsNothing);
      expect(find.textContaining('!'), findsNothing);
    });

    // Its stage now in the calling colour, in both views of its plate.
    testWidgets('a task waiting for the owner calls by its stage now', (
      tester,
    ) async {
      for (final view in const [HeldView.full, HeldView.compact]) {
        await show(
          tester,
          _Held([
            held(80, 'the header', state: 'WAITS FOR YOU', calling: true),
          ]),
          view: view,
        );
        final brightness = Theme.of(tester.element(key('held-header')))
            .brightness;
        final of = view == HeldView.full
            ? 'held-80-stage-build'
            : 'held-80-cell-build';
        expect(fill(tester, of), markCalling(brightness), reason: '$view');
      }
    });

    testWidgets('a task waiting for the owner calls by its stage in a line '
        'too', (tester) async {
      await showLine(
        tester,
        _Held([held(80, 'the header', state: 'WAITS FOR YOU', calling: true)]),
      );
      final brightness = Theme.of(tester.element(key('held-header')))
          .brightness;
      expect(fill(tester, 'held-80-line-stage'), markCalling(brightness));
    });

    // The rule of the share moved from the line of the console to the
    // plate (task 237).
    testWidgets('the pill keeps to its share of a narrow plate, the title '
        'the rest', (tester) async {
      await show(
        tester,
        _Held([
          held(
            80,
            'the header',
            state: 'WAITS FOR YOU',
            calling: true,
            pill: const TrackerPill(
              words: 'WAITS FOR YOU',
              colour: Color(0xFFFF8C1A),
              stage:
                  'Acceptance of the whole release by the owner, at length, '
                  'with every one of its tasks read again and tried by hand',
              onPlate: true,
            ),
          ),
        ]),
        width: 480,
      );
      expect(tester.takeException(), isNull);
      final state = key('held-80-state');
      final plate = tester.getRect(key('held-80-plate'));
      expect(
        tester.getSize(state).width,
        lessThanOrEqualTo((plate.width - 8) * HeldMeasures.stateShare),
      );
      final said = tester.renderObject<RenderParagraph>(
        find.descendant(of: state, matching: find.text('WAITS FOR YOU')),
      );
      expect(said.didExceedMaxLines, isFalse);
      final stage = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: state,
          matching: find.textContaining('Acceptance of the whole'),
        ),
      );
      expect(stage.didExceedMaxLines, isTrue);
      expect(words(tester, 'held-80'), 'the header');
    });

    testWidgets('a press on the number or the title opens the tab', (
      tester,
    ) async {
      await show(tester, _Held([held(80, 'the header'), held(81, 'the next')]));
      final second = key('held-81');
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      // The hand over the number, which is no words to choose.
      await mouse.moveTo(tester.getCenter(key('held-81-number')));
      await tester.pump();
      expect(
        RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
        SystemMouseCursors.click,
      );
      await tester.tapAt(
        tester.getCenter(second),
        kind: PointerDeviceKind.mouse,
      );
      await tester.tapAt(
        tester.getCenter(key('held-80-number')),
        kind: PointerDeviceKind.mouse,
      );
      expect(opened, ['#81', '#80']);
    });

    // Task 541: «хочу чтобы нажатие на плашку задачи или эпика во вкладках в
    // любом месте открывало эпик/задачу» (the owner, 2026-12-26).
    testWidgets('a press anywhere on a plate or a heading opens its item '
        'once', (tester) async {
      tester.view.physicalSize = const Size(900, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      Future<void> press(Offset at) =>
          tester.tapAt(at, kind: PointerDeviceKind.mouse);
      for (final view in const [HeldView.full, HeldView.compact]) {
        await show(tester, epicOfSix(long: true), view: view);
        for (final n in [246, 237]) {
          opened.clear();
          final plate = tester.getRect(key('held-$n-plate'));
          await press(plate.topLeft + const Offset(3, 3));
          await press(plate.bottomRight - const Offset(3, 3));
          await press(tester.getCenter(key('held-$n')));
          await press(
            tester.getCenter(
              key(view == HeldView.full ? 'held-$n-stages' : 'held-$n-cells'),
            ),
          );
          expect(opened, List.filled(4, '#$n'), reason: view.name);
        }

        opened.clear();
        final band = tester.getRect(key('held-207-band'));
        await press(band.topLeft + const Offset(3, 3));
        await press(tester.getCenter(key('held-207-state')));
        await press(tester.getCenter(key('held-207-count')));
        await press(
          tester.getCenter(
            key(view == HeldView.full ? 'held-207-stages' : 'held-207-now'),
          ),
        );
        expect(opened, List.filled(4, '#207'), reason: view.name);

        // Between its tasks nothing is pressed; the sign is the plate's.
        opened.clear();
        final first = tester.getRect(key('held-237-plate'));
        final next = tester.getRect(key('held-238-plate'));
        await press(Offset(first.center.dx, (first.bottom + next.top) / 2));
        expect(opened, isEmpty, reason: view.name);
        await press(tester.getCenter(key('held-237-sign')));
        expect(opened, ['#237'], reason: view.name);
      }
    });

    testWidgets('an epic with nothing under its heading opens by all of it', (
      tester,
    ) async {
      await show(
        tester,
        _Held([held(207, 'alone', kind: HeldKind.epic, stage: 'work')]),
      );
      final section = tester.getRect(key('held-207-section'));
      await tester.tapAt(
        section.bottomCenter - const Offset(0, 2),
        kind: PointerDeviceKind.mouse,
      );
      expect(opened, ['#207']);
    });

    testWidgets('words dragged over on a plate are chosen, and open '
        'nothing', (tester) async {
      final tasks = _Held([held(80, 'the header')]);
      addTearDown(tasks.dispose);
      final selection = WordsSelection(onChosen: () {});
      await pump(
        tester,
        session(
          project,
          summary: SessionSummary(overall: 'the console field', at: now),
        ),
        held: tasks,
        selection: selection,
      );
      final title = tester.getRect(key('held-80'));
      final mouse = await tester.startGesture(
        title.centerLeft + const Offset(1, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await mouse.moveTo(title.center);
      await tester.pump();
      await mouse.moveTo(title.centerRight - const Offset(1, 0));
      await tester.pump();
      await mouse.up();
      await tester.pump();
      expect(selection.text, 'the header');
      expect(opened, isEmpty);
    });

    testWidgets('its title reads as written, not as markdown', (tester) async {
      await show(
        tester,
        _Held([held(80, r'the *header* of `a_b` [x](y) \ #1')]),
      );
      expect(words(tester, 'held-80'), r'the *header* of `a_b` [x](y) \ #1');
    });

    testWidgets('it is read anew as it is renamed, and goes as the session '
        'lets it go', (tester) async {
      final tasks = _Held([held(80, 'the header')]);
      addTearDown(tasks.dispose);
      await pump(tester, session(project), held: tasks);
      expect(words(tester, 'held-80'), 'the header');

      tasks.tasks = [held(80, 'the header, renamed')];
      await tester.pump();
      expect(words(tester, 'held-80'), 'the header, renamed');

      tasks.tasks = [];
      await tester.pump();
      expect(key('held-80'), findsNothing);
      expect(tester.getSize(key('session-words')).height, 0);
    });

    // Task 237, new case 18: the tracker read anew.
    testWidgets('a stage passed moves the fill on, the plates staying', (
      tester,
    ) async {
      for (final view in [HeldView.full, HeldView.compact]) {
        final tasks = _Held([
          held(207, 'the epic', kind: HeldKind.epic, stage: 'work'),
          held(80, 'the header', within: 207),
          held(81, 'the next', within: 207),
        ]);
        await show(tester, tasks, view: view);
        final prefix = view == HeldView.full ? 'stage' : 'cell';
        final now = fill(tester, 'held-80-$prefix-build');
        final plates = [
          tester.getRect(key('held-80-plate')),
          tester.getRect(key('held-81-plate')),
        ];
        tasks.tasks = [
          held(207, 'the epic', kind: HeldKind.epic, stage: 'work'),
          held(80, 'the header', within: 207, stage: 'review'),
          held(81, 'the next', within: 207),
        ];
        await tester.pump();
        expect(fill(tester, 'held-80-$prefix-review'), now, reason: '$view');
        expect(
          fill(tester, 'held-80-$prefix-build'),
          isNot(now),
          reason: '$view',
        );
        expect(
          [
            tester.getRect(key('held-80-plate')),
            tester.getRect(key('held-81-plate')),
          ],
          plates,
          reason: '$view',
        );
      }
    });

    // Task 237, new case 21: the words chosen in the header go with its
    // view, as they go when the field says something else.
    testWidgets('a turn of the view lets the words chosen go', (tester) async {
      final selection = WordsSelection(onChosen: () {});
      final tasks = _Held([held(80, 'the header of the task')]);
      addTearDown(tasks.dispose);
      Future<void> look(HeldView view) => pump(
        tester,
        session(
          project,
          summary: SessionSummary(overall: 'the console field', at: now),
        ),
        held: tasks..view = view,
        selection: selection,
      );
      await look(HeldView.full);
      final title = tester.getRect(key('held-80'));
      final mouse = await tester.startGesture(
        title.centerLeft + const Offset(1, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await mouse.moveTo(title.center);
      await tester.pump();
      await mouse.moveTo(title.centerRight - const Offset(1, 0));
      await tester.pump();
      await mouse.up();
      await tester.pump();
      await mouse.removePointer();
      expect(selection.text, 'the header of the task');

      await look(HeldView.full);
      expect(selection.text, 'the header of the task', reason: 'the same');

      await look(HeldView.compact);
      await tester.pump();
      expect(selection.text, isEmpty);
    });

    // Task 500: «в задачах в режиме компактно можно обрезать название, чтобы
    // всё было одной строкой» (the owner, 2026-12-25).
    group('in the compact view a task takes one line', () {
      const long =
          'the run of the queue stays behind the row before when the '
          'conversation goes to another window or leaves the one it was in';
      final manyStages = [
        for (var index = 0; index < 30; index++)
          TrackerStageMark(id: index == 9 ? 'build' : 's$index', name: 'Build'),
      ];

      bool cut(WidgetTester tester, String of) => tester
          .renderObject<RenderParagraph>(
            find.descendant(of: key(of), matching: find.byType(RichText)),
          )
          .didExceedMaxLines;

      for (final width in [480.0, 800.0]) {
        testWidgets('whatever its title, its state and its cycle, at $width', (
          tester,
        ) async {
          await show(
            tester,
            _Held([
              held(80, 'short'),
              held(81, long),
              held(82, long, state: 'WAITS FOR YOU', calling: true),
              held(83, long, stage: null),
              held(84, long, of: longCycle),
              held(85, long, of: manyStages),
              held(207, 'the epic', kind: HeldKind.epic, stage: 'work'),
              held(86, long, within: 207),
            ]),
            view: HeldView.compact,
            width: width,
          );
          expect(tester.takeException(), isNull);
          final one = tester.getSize(key('held-80-plate')).height;
          for (final n in [81, 82, 83, 84, 85, 86]) {
            final plate = tester.getRect(key('held-$n-plate'));
            // The state's pill, two points down, adds less than a point.
            expect(plate.height, closeTo(one, 1), reason: '#$n');
            expect(cut(tester, 'held-$n'), isTrue, reason: '#$n');
            // The number is whole and in its plate; so is the state.
            expect(cut(tester, 'held-$n-number'), isFalse, reason: '#$n');
            if (n != 83) {
              final cells = tester.getRect(key('held-$n-cell-build'));
              expect(
                cells.left,
                greaterThan(tester.getRect(key('held-$n-number')).right),
                reason: '#$n',
              );
              expect(
                cells.center.dy,
                inInclusiveRange(plate.top, plate.bottom),
              );
            }
          }
          final state = tester.getRect(key('held-82-state'));
          expect(
            state.right,
            lessThan(tester.getRect(key('held-82-plate')).right),
          );
          expect(
            state.left,
            greaterThan(tester.getRect(key('held-82-cells')).right),
          );
        });
      }

      testWidgets('a short title is whole, a long name of the stage taking '
          'the room it leaves', (tester) async {
        await show(
          tester,
          _Held([
            held(80, 'short', of: longCycle),
            held(81, long, of: longCycle),
          ]),
          view: HeldView.compact,
          width: 800,
        );
        expect(cut(tester, 'held-80'), isFalse);
        expect(
          tester.getSize(key('held-80-cells')).width,
          greaterThan(tester.getSize(key('held-81-cells')).width),
        );
        // A long title keeps its share of the line beside a long stage.
        final plate = tester.getRect(key('held-81-plate'));
        expect(
          tester.getRect(key('held-81')).right - plate.left,
          greaterThan(plate.width * 0.3),
        );
      });

      // Task 618: «в режиме Компактно давай выравнивать этапы по правому
      // краю» (the owner, 2026-12-29).
      for (final width in [480.0, 800.0]) {
        testWidgets('its stages end at the right, whatever its title, or '
            'before its state, at $width', (tester) async {
          await show(
            tester,
            _Held([
              held(80, 'short'),
              held(81, 'a title twice as long'),
              held(82, long),
              held(83, 'short', stage: 'review'),
              held(84, 'short', state: 'WAITS FOR YOU', calling: true),
              held(207, 'the epic', kind: HeldKind.epic, stage: 'work'),
              held(85, 'short', within: 207),
            ]),
            view: HeldView.compact,
            width: width,
          );
          for (final n in [80, 81, 82, 83, 85]) {
            expect(
              tester.getRect(key('held-$n-cells')).right,
              moreOrLessEquals(
                tester.getRect(key('held-$n-plate')).right -
                    HeldMeasures.platePadding(HeldView.compact).right,
                epsilon: 0.5,
              ),
              reason: '#$n',
            );
          }
          // The room between the stages and the state is the state's own.
          expect(
            tester.getRect(key('held-84-cells')).right,
            moreOrLessEquals(
              tester.getRect(key('held-84-state')).left - 6,
              epsilon: 0.5,
            ),
          );
          // What a short title leaves stands before the stages.
          expect(
            tester.getRect(key('held-80-cells')).left -
                tester.getRect(key('held-80')).right,
            greaterThan(8),
          );
          expect(
            tester.getRect(key('held-80')).left,
            tester.getRect(key('held-82')).left,
          );
        });
      }

      testWidgets('what is cut is whole in a tooltip, what is whole has none', (
        tester,
      ) async {
        await show(
          tester,
          _Held([held(80, 'short'), held(81, long, of: longCycle)]),
          view: HeldView.compact,
          width: 480,
        );
        Finder tip(String of) =>
            find.ancestor(of: key(of), matching: find.byType(Tooltip));
        expect(tip('held-80'), findsNothing);
        expect(tip('held-80-cell-now'), findsNothing);
        expect(tester.widget<Tooltip>(tip('held-81')).message, '#81 $long');
        expect(
          tester.widget<Tooltip>(tip('held-81-cell-now')).message,
          startsWith('Согласование с заказчиком и всей командой выпуска'),
        );
        // A press on the title cut opens the task still.
        await tester.tap(key('held-81'));
        expect(opened, ['#81']);
      });
    });

    // Task 237, new case 22: the narrowest centre, every view, both themes,
    // both languages, nothing out of its bounds.
    for (final brightness in Brightness.values) {
      for (final locale in const [Locale('en'), Locale('ru')]) {
        testWidgets('nothing overflows at 480 × 360, ${brightness.name}, '
            '$locale', (tester) async {
          tester.view.physicalSize = const Size(480, 360);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          for (final long in [false, true]) {
            for (final view in const [HeldView.full, HeldView.compact]) {
              await show(
                tester,
                epicOfSix(long: long),
                view: view,
                width: 480,
                brightness: brightness,
                locale: locale,
                // Under the half of the Conversation it may have, which
                // scrolls (the centre's case of task 182).
                scrolls: true,
              );
              expect(
                tester.takeException(),
                isNull,
                reason: '$view${long ? ', the stages named long' : ''}',
              );
            }
          }
        });
      }
    }
  });

  /// «кратко показать остальные задачи этой сессии — выполненные и
  /// снятые: номер и состояние, нажатие открывает вкладку задачи, при
  /// наведении — полное название» (the owner's task 182, 2026-12-08).
  /// Chips since task 237, in a contour of the Archive's colour; at the top
  /// of the Conversation till task 567, on a periodic task's tab still.
  group('the chip of a task closed', () {
    late List<int> opened;
    setUp(() => opened = []);

    ClosedTask closed(
      int number, {
      bool done = true,
      String? title,
      String? of,
      VoidCallback? open,
    }) => (
      project: of ?? project,
      number: number,
      done: done,
      title: title ?? 'the task $number',
      open: open ?? () => opened.add(number),
    );

    Finder task(int number, {String? of}) =>
        find.byKey(ValueKey('session-words-closed-${of ?? project}#$number'));

    String said(WidgetTester tester, int number, {String? of}) => tester
        .widget<Text>(
          find.byKey(
            ValueKey('session-words-closed-${of ?? project}#$number-words'),
          ),
        )
        .textSpan!
        .toPlainText();

    Future<void> show(WidgetTester tester, List<ClosedTask> closed) =>
        tester.pumpWidget(
          MaterialApp(
            home: Material(
              child: Align(
                alignment: Alignment.topLeft,
                child: Row(
                  children: [for (final task in closed) HeldClosedChip(task)],
                ),
              ),
            ),
          ),
        );

    /// «цвет - серый. галочка перед задачей, а не после» (the owner's task
    /// 182, 2026-12-08); the tick green and the cross red of the palette,
    /// as the stages' (task 237).
    testWidgets('has the sign of how it ended before its number', (
      tester,
    ) async {
      await show(tester, [closed(89), closed(118, done: false), closed(7)]);

      expect(
        [
          for (final number in [89, 118, 7]) said(tester, number),
        ],
        ['✓ #89', '✗ #118', '✓ #7'],
      );
      final brightness = Theme.of(tester.element(task(89))).brightness;
      List<Color?> colours(int number) => [
        for (final span
            in (tester
                        .widget<Text>(
                          find.byKey(
                            ValueKey(
                              'session-words-closed-$project#$number-words',
                            ),
                          ),
                        )
                        .textSpan!
                    as TextSpan)
                .children!)
          span.style?.color,
      ];
      // Its number in the quiet words of a row on no section's ground, as
      // the Agents block writes them (task 260).
      final theme = Theme.of(tester.element(task(89)));
      final quiet = quietIn(theme, theme.textTheme.bodySmall, null)!.color;
      expect(colours(89), [
        sectionHueColour(SectionHue.green, brightness),
        quiet,
      ]);
      expect(colours(118), [
        sectionHueColour(SectionHue.red, brightness),
        quiet,
      ]);
    });

    /// Two projects' tasks may have one number: each is its own.
    testWidgets('two of one number from two projects, each shown and '
        'pressed on its own', (tester) async {
      final pressed = <String>[];
      await show(tester, [
        closed(89, of: '/a', open: () => pressed.add('/a')),
        closed(89, of: '/b', done: false, open: () => pressed.add('/b')),
      ]);

      final a = task(89, of: '/a');
      final b = task(89, of: '/b');
      expect(a, findsOne);
      expect(b, findsOne);
      expect(said(tester, 89, of: '/a'), '✓ #89');
      expect(said(tester, 89, of: '/b'), '✗ #89');
      await tester.tapAt(tester.getCenter(b), kind: PointerDeviceKind.mouse);
      await tester.tapAt(tester.getCenter(a), kind: PointerDeviceKind.mouse);
      expect(pressed, ['/b', '/a']);
    });

    testWidgets('a click opens the task, the pointer over it shows its '
        'title', (tester) async {
      await show(tester, [
        closed(89, title: 'Pay by card'),
        closed(118, done: false),
      ]);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(task(89)));
      await tester.pump();
      expect(
        RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
        SystemMouseCursors.click,
      );
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Pay by card'), findsOneWidget);

      await tester.tapAt(
        tester.getCenter(task(118)),
        kind: PointerDeviceKind.mouse,
      );
      expect(opened, [118]);
    });
  });

  testWidgets('outside git, no branch', (tester) async {
    final plain = Directory('${root.path}/plain')..createSync();
    await pump(tester, session(plain.resolveSymbolicLinksSync()));

    expect(heading(tester), 'panel  ·  working 3 min  ·  plain');

    // One made there is told of (task 593).
    Directory('${plain.path}/.git').createSync();
    File('${plain.path}/.git/HEAD').writeAsStringSync('ref: refs/heads/new\n');
    repository.value++;
    await tester.pumpAndSettle();
    expect(heading(tester), contains('new'));
    await tester.pumpWidget(const SizedBox());
    repository.value++;
    expect(tester.takeException(), isNull);
  });
}

/// The epic each task of a case is in, by their numbers.
final _epicOf = <int, int>{};

/// The tasks a session holds, as the window's tracker would tell them. Its
/// [board] is a column of the plates and sections the window's draws
/// (`TrackerBoard`, whose own tests see to what stands on it and in what
/// order), a task under the epic [_epicOf] names.
final class _Held extends ChangeNotifier implements HeldTasks {
  _Held(this._tasks);

  List<HeldTask> _tasks;

  List<HeldTask> get tasks => _tasks;

  set tasks(List<HeldTask> tasks) {
    _tasks = tasks;
    notifyListeners();
  }

  HeldView view = HeldView.full;
  final _stages = <int, GlobalKey>{};

  /// Words of the board that no task here says, as another session changes
  /// them.
  String _more = '';

  set more(String more) {
    _more = more;
    notifyListeners();
  }

  @override
  String get said => _tasks.isEmpty
      ? ''
      : [
          view.name,
          for (final task in _tasks) '${task.ref} ${task.title}',
          _more,
        ].join('\n');

  HeldKeyed _keyed(HeldTask task) =>
      (task: task, stages: _stages[task.number] ??= GlobalKey());

  /// Hears of the tasks itself, as the window's does.
  @override
  Widget board(BuildContext context, {required EdgeInsets padding}) =>
      ListenableBuilder(
        listenable: this,
        builder: (context, _) => _board(context, padding),
      );

  Widget _board(BuildContext context, EdgeInsets padding) {
    final named = {
      for (final task in _tasks)
        if (task.kind != HeldKind.task) task.number,
    };
    return Padding(
      padding: padding,
      child: Column(
        key: const ValueKey('held-header'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: HeldMeasures.gap,
        children: [
          for (final task in _tasks)
            if (task.kind != HeldKind.task)
              HeldItemSection(
                _keyed(task),
                paint: blockPaint(context, task.block),
                view: view,
                rows: [
                  for (final each in _tasks)
                    if (_epicOf[each.number] == task.number)
                      HeldTaskPlate(
                        _keyed(each),
                        view: view,
                        epic: blockPaint(context, task.block),
                      ),
                ],
              )
            else if (!named.contains(_epicOf[task.number]))
              HeldTaskPlate(_keyed(task), view: view),
        ],
      ),
    );
  }

  /// The folders of the tasks held, which a name alone is read from
  /// before the session's ([HeldTasks.folders]).
  @override
  List<MdTaskFolder> folders = const [];

  @override
  Future<void>? get foldersPending => pending;

  /// The snapshots of tasks held before still coming
  /// ([HeldTasks.foldersPending]).
  Future<void>? pending;
}

/// [child] under [cards], when there are any.
Widget _maybeCards(SessionCardsOf? cards, Widget child) =>
    cards == null ? child : SessionCardsScope(cards: cards, child: child);

/// The cards of sessions as the window's `SessionHeldCards` answers for
/// them, from [parts].
final class _Cards implements SessionCardsOf {
  _Cards(this.parts);

  final SessionCardParts? Function(String session) parts;

  @override
  SessionCardParts? partsOf(String session) => parts(session);
}

/// [child], telling [built] its [name] each time it is built anew.
class _Built extends StatefulWidget {
  const _Built(this.name, this.built, {required this.child});

  final String name;
  final List<String> built;
  final Widget child;

  @override
  State<_Built> createState() => _BuiltState();
}

class _BuiltState extends State<_Built> {
  @override
  void initState() {
    super.initState();
    widget.built.add(widget.name);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
