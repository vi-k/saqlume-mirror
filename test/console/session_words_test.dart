import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/formatting.dart' show formatClockTime;
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/console/claude_theme.dart' show claudeTheme;
import 'package:saqlume/console/console_font.dart' show ConsoleFont;
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/console/console_palette.dart'
    show consoleAccent, consoleTextStyle, consoleTheme, panelGround;
import 'package:saqlume/console/conversation_view.dart' show ConversationShow;
import 'package:saqlume/console/drawer_colour.dart' show trackerTaskPaint;
import 'package:saqlume/console/session_heading.dart';
import 'package:saqlume/console/session_words.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/context_window.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/markdown/md_glyphs.dart' show MdFrameInks, MdPaint;
import 'package:saqlume/markdown/md_grid_view.dart' show MdTaskFolder;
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
import 'package:saqlume/tracker/tracker_grid.dart' show trackerHeadingSignSize;
import 'package:saqlume/tracker/tracker_model.dart' show TrackerTaskType;
import 'package:saqlume/tracker/tracker_pill.dart';
import 'package:saqlume/tracker/tracker_row_parts.dart' show TrackerTypeSign;

/// The field under a session's console, with what the agent said, and the
/// session's line of state at the bottom of the centre: its name, then what
/// the owner wants at hand — its state and how long, its folder, its branch
/// with what is not pushed. The owner's word of 2026-11-06, «давай первые
/// три».
void main() {
  late Directory root;
  late String project;
  late String near;
  late Map<String, Map<String, String>> said;
  late List<Uri> opened;
  late ConsoleLinks links;

  setUp(() {
    opened = [];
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

  setUp(
    () => links = ConsoleLinks(
      opener: _Opener(opened),
      home: root.path,
      hostNames: const {},
      note: (_) {},
      beep: () {},
    ),
  );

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
    ValueChanged<ConversationShow>? onShow,
    HeldTasks? held,
    bool blank = false,
    MdFrameInks? inks,
  }) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      SessionWordsField(
        session: session,
        links: links,
        selection: selection,
        onShow: onShow,
        held: held,
        blank: blank,
        inks: inks,
      ),
      SessionStatusLine(session: session, watch: watch),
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
    ValueChanged<ConversationShow>? onShow,
    HeldTasks? held,
    bool blank = false,
    Locale locale = const Locale('en'),
    MdFrameInks? inks,
    Brightness brightness = Brightness.dark,
  }) async {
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
                width: 800,
                child: SessionSectionsScope(
                  notifier: sections ?? SessionSections(),
                  child: SessionHeadingScope(
                    heading: heading ?? SessionHeading.initial,
                    child: _maybeCards(
                      cards,
                      both(
                        session,
                        selection: selection,
                        onShow: onShow,
                        held: held,
                        blank: blank,
                        inks: inks,
                      ),
                    ),
                  ),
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

    final tint = green.colour(Brightness.dark);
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
    final field =
        tester
                .widget<DecoratedBox>(
                  find.byKey(const ValueKey('session-words')),
                )
                .decoration
            as BoxDecoration;
    expect(field.color, panelGround(Brightness.dark));
    expect(field.border, isNull);
    // History's green, not the section's: «цвет, как в истории» (the
    // owner, 2026-11-12).
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('session-words-overall')))
          .style
          ?.color,
      consoleAccent(Brightness.dark),
    );
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('session-words-overall-mark')),
          )
          .style
          ?.color,
      consoleAccent(Brightness.dark),
    );
    expect(tint, isNot(consoleAccent(Brightness.dark)));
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

    Future<void> shown(double percent) => pump(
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

    for (final vendor in [AgentVendor.codex, AgentVendor.agy]) {
      await shown(compacting, id: 's3', vendor: vendor);
      expect(heading(tester), 'panel  ·  saqlume', reason: vendor.name);
    }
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

  /// The name went to the line of state (the owner, 2026-11-09), and the
  /// line that parted it from the lines under it went with it: the field
  /// is what was said, and nothing when nothing was.
  testWidgets('the field is there only when something is said', (tester) async {
    final field = find.byKey(const ValueKey('session-words'));
    await pump(
      tester,
      session(
        project,
        summary: SessionSummary(overall: 'Чиню панель', at: now),
      ),
    );
    expect(field, findsOneWidget);
    expect(find.byKey(const ValueKey('session-status')), findsOneWidget);
    expect(
      tester.getBottomLeft(field).dy,
      tester.getTopLeft(find.byType(SessionStatusLine)).dy,
    );
    // On the side panels' ground under a line of its double rule, in the
    // text's colour, as wide as the field: «разделительную полосу не рисуй,
    // а сделай её из псевдографики - двойной горизонтальной черты» (the
    // owner, 2026-11-11), «цвет фона сводки - как у панелей» (2026-11-13).
    final console = consoleTheme(Brightness.dark);
    final outer =
        tester.widget<DecoratedBox>(field).decoration as BoxDecoration;
    expect(outer.color, panelGround(Brightness.dark));
    expect(outer.color, isNot(console.background));
    expect(outer.border, isNull, reason: 'no line drawn');
    final rule = find.byKey(const ValueKey('session-words-rule'));
    final ruled = tester.widget<Text>(rule);
    // One line, not two: «разделительная полоса почему-то очень яркая.
    // там такой же цвет как у текста в консоли? если да, то сделай
    // одинарную черту» (the owner, 2026-11-11).
    // Double again, in the console's grey: «сделай её серым консольным»,
    // «сделай двойную черту. цвет оставь» (the owner, 2026-11-12).
    expect(ruled.data, matches(RegExp(r'^═+$')));
    expect(ruled.style?.color, console.brightBlack);
    expect(ruled.style?.fontFamily, consoleTextStyle.fontFamily);
    expect(ruled.maxLines, 1);
    expect(tester.getTopLeft(rule).dy, tester.getTopLeft(field).dy);
    expect(tester.getSize(rule).width, tester.getSize(field).width);

    await pump(tester, session(project));
    expect(field, findsNothing, reason: 'nothing said');
    expect(find.byKey(const ValueKey('session-status')), findsOneWidget);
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

    testWidgets('is told to the console, not copied, the keys staying', (
      tester,
    ) async {
      await pump(
        tester,
        session(
          project,
          summary: SessionSummary(overall: 'чиню панель', at: now),
        ),
        selection: selection,
      );
      final before = FocusManager.instance.primaryFocus;
      final line = tester.getRect(
        find.byKey(const ValueKey('session-words-overall')),
      );
      await drag(
        tester,
        line.centerLeft + const Offset(1, 0),
        line.centerRight - const Offset(1, 0),
      );
      expect(copied, isEmpty, reason: 'Command-C copies, not the release');
      expect(selection.text, 'чиню панель');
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

    // «при изменении сводки убирай выделение - сейчас выделение смещается
    // на другой текст» (the owner's TODO.md, 2026-11-15).
    testWidgets('goes when the field says something else', (tester) async {
      Future<void> said(String step) => pump(
        tester,
        session(
          project,
          summary: SessionSummary(overall: step, at: now),
        ),
        selection: selection,
      );
      await said('чиню панель');
      final line = tester.getRect(
        find.byKey(const ValueKey('session-words-overall')),
      );
      await drag(
        tester,
        line.centerLeft + const Offset(1, 0),
        line.centerRight - const Offset(1, 0),
      );
      expect(selection.text, 'чиню панель');

      await said('чиню панель');
      expect(selection.text, 'чиню панель', reason: 'the same words');

      await said('пишу тест выделения');
      await tester.pump();
      expect(selection.text, isEmpty);
    });

    /// A task taken, renamed or let go changes the field's words: the words
    /// chosen go with the selection, and Command-C in the console copies
    /// none it cannot see (the owner's task 80, 2026-12-04).
    testWidgets('goes as a task is taken, renamed and let go', (tester) async {
      final said = session(
        project,
        summary: SessionSummary(overall: 'чиню панель', at: now),
      );
      HeldTask task(String title) => (
        type: TrackerTaskType.feature,
        label: '#80 $title',
        state: 'in progress',
        pill: const SizedBox.shrink(),
        open: () {},
        turnType: () {},
        stages: null,
        epic: null,
      );
      final tasks = _Held([task('the header')]);
      addTearDown(tasks.dispose);
      Future<void> choose() async {
        final line = tester.getRect(
          find.byKey(const ValueKey('session-words-overall')),
        );
        await drag(
          tester,
          line.centerLeft + const Offset(1, 0),
          line.centerRight - const Offset(1, 0),
        );
        expect(selection.text, 'чиню панель');
      }

      await pump(tester, said, selection: selection);
      await choose();
      await pump(tester, said, selection: selection, held: tasks);
      await tester.pump();
      expect(selection.text, isEmpty, reason: 'taken');
      selection.letGo();
      expect(selection.text, isEmpty);

      await choose();
      tasks.tasks = [task('the header, renamed')];
      await tester.pump();
      await tester.pump();
      expect(selection.text, isEmpty, reason: 'renamed');

      await choose();
      await pump(tester, said, selection: selection);
      await tester.pump();
      expect(selection.text, isEmpty, reason: 'let go');
    });

    testWidgets('takes the words of several lines, not their signs', (
      tester,
    ) async {
      await pump(
        tester,
        session(
          project,
          summary: SessionSummary(
            ask: 'чиню панель',
            overall: 'вид консоли',
            at: now,
          ),
        ),
        selection: selection,
      );
      final first = tester.getRect(
        find.byKey(const ValueKey('session-words-overall-mark')),
      );
      final last = tester.getRect(
        find.byKey(const ValueKey('session-words-ask-time')),
      );
      await drag(
        tester,
        first.centerLeft + const Offset(1, 0),
        last.centerRight - const Offset(1, 0),
      );
      expect(
        selection.text,
        'вид консоли\nчиню панель',
        reason:
            'no sign, '
            'no time, the lines apart',
      );
    });

    /// «выделение в сводке скачет, когда промпт сжимается/раскрывается при
    /// наведении» (the owner, 2026-11-12): the selection holds to places in
    /// the text. Nothing opens the message under the pointer since «тултипы
    /// нигде не нужы» (the owner, 2026-11-28): its words stay where they are
    /// under it and are chosen there.
    testWidgets('keeps the owner\'s message as it is under the pointer, '
        'its words chosen there', (tester) {
      // The clock of [pump] for the frames after it too: a time drawn on
      // another day is wider, and the words would break elsewhere.
      return withClock(Clock.fixed(now), () async {
        await pump(
          tester,
          session(
            project,
            summary: SessionSummary(
              ask: List.filled(200, 'word').join(' '),
              overall: 'вид консоли',
              at: now,
            ),
          ),
          selection: selection,
        );
        final ask = find.byKey(const ValueKey('session-words-ask'));
        String shown() => tester.widget<Text>(ask).textSpan!.toPlainText();
        final folded = shown();
        expect(folded, endsWith('…'));
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: tester.getCenter(ask));
        await tester.pump();
        expect(shown(), folded, reason: 'not opened under the pointer');
        expect(
          find.byKey(const ValueKey('session-words-answer')),
          findsNothing,
          reason: 'nor shown whole over the field',
        );

        await mouse.down(tester.getTopLeft(ask) + const Offset(1, 4));
        await tester.pump();
        await mouse.moveTo(tester.getTopLeft(ask) + const Offset(60, 4));
        await tester.pump();
        await mouse.up();
        await tester.pump();
        expect(selection.text, startsWith('word'));
        expect(shown(), folded, reason: 'the words are chosen');
        await mouse.removePointer();
      });
    });
  });

  /// The task first, whenever it was said, the owner's message under it,
  /// no step: «первой всегда стоит задача (если есть). дальше три строки
  /// промптов», «"Сейчас" в сводку не надо» (the owner, 2026-11-28). The
  /// three stood by their times before, «порядок между всеми тремя - по
  /// времени» (2026-11-12).
  testWidgets('the task first, the message under it, whenever each was '
      'said, and no step', (tester) async {
    List<String> order() {
      final labels = [
        for (final line in ['overall', 'ask', 'now'])
          if (find
              .byKey(ValueKey('session-words-$line-mark'))
              .evaluate()
              .isNotEmpty)
            line,
      ];
      return labels..sort(
        (a, b) => tester
            .getTopLeft(find.byKey(ValueKey('session-words-$a-mark')))
            .dy
            .compareTo(
              tester
                  .getTopLeft(find.byKey(ValueKey('session-words-$b-mark')))
                  .dy,
            ),
      );
    }

    Future<void> said({required DateTime task, required DateTime asked}) =>
        pump(
          tester,
          session(
            project,
            summary: SessionSummary(
              overall: 'the console field',
              overallAt: task,
              now: 'writing the `field` test',
              nowAt: now,
              ask: 'merge it',
              askAt: asked,
              at: now,
            ),
          ),
        );

    final asked = now.subtract(const Duration(minutes: 5));
    await said(task: asked.subtract(const Duration(hours: 1)), asked: asked);
    expect(order(), ['overall', 'ask']);
    expect(find.byKey(const ValueKey('session-words-now')), findsNothing);
    expect(find.textContaining('writing the'), findsNothing);
    // The message right under the task: «убери отступы между строками»
    // (the owner, 2026-11-26).
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('session-words-ask'))).dy -
          tester
              .getBottomLeft(
                find.byKey(const ValueKey('session-words-overall')),
              )
              .dy,
      0,
    );

    await said(task: now, asked: asked);
    expect(order(), ['overall', 'ask'], reason: 'said after the message');

    // A step alone: nothing to show.
    await pump(
      tester,
      session(
        project,
        summary: SessionSummary(now: 'writing the field test', at: now),
      ),
    );
    expect(find.byKey(const ValueKey('session-words')), findsNothing);
  });

  /// A picker answer of two in the field, with [inks] for its colours: its
  /// words, and the colour and the weight of each of its pieces.
  Future<
    ({
      String text,
      Map<String, Color?> colours,
      Map<String, FontWeight?> weights,
    })
  >
  pickerAnswer(WidgetTester tester, {MdFrameInks? inks}) async {
    await pump(
      tester,
      session(
        project,
        summary: SessionSummary(
          ask: '\u001CЦвет →\u001D Серый; \u001CВес →\u001D Обычный',
          at: now,
        ),
      ),
      inks: inks,
    );
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: find.byKey(const ValueKey('session-words-ask')),
        matching: find.byType(RichText),
      ),
    );
    final colours = <String, Color?>{};
    final weights = <String, FontWeight?>{};
    void walk(InlineSpan span, TextStyle? inherited) {
      final style = inherited?.merge(span.style) ?? span.style;
      if (span is TextSpan) {
        if (span.text case final text? when text.trim().isNotEmpty) {
          colours[text.trim()] = style?.color;
          weights[text.trim()] = style?.fontWeight;
        }
        for (final child in span.children ?? const <InlineSpan>[]) {
          walk(child, style);
        }
      }
    }

    walk(paragraph.text, null);
    return (
      text: paragraph.text.toPlainText(),
      colours: colours,
      weights: weights,
    );
  }

  /// With the Conversation's colours, as the window gives them, the
  /// questions in its questions' colour and not bold: «в шапке тоже крась
  /// бирюзовым» (the owner's task 100, 2026-12-05).
  testWidgets("a picker answer's questions in the Conversation's colour, "
      'not bold, with its colours', (tester) async {
    const question = Color(0xFF00AAAA), said = Color(0xFFEE8800);
    final (text: _, :colours, :weights) = await pickerAnswer(
      tester,
      inks: (
        said: said,
        saidGround: const Color(0xFF101010),
        task: const Color(0xFF0088EE),
        taskGround: const Color(0xFF101010),
        step: const Color(0xFF0066AA),
        stepGround: const Color(0xFF101010),
        question: question,
        asking: const Color(0xFFEECC00),
      ),
    );
    final bold = MdPaint.of(
      tester.element(find.byKey(const ValueKey('session-words-ask'))),
    ).bold.fontWeight;
    for (final piece in ['Цвет →', 'Вес →']) {
      expect(colours[piece], question, reason: piece);
      expect(weights[piece], isNot(bold), reason: piece);
    }
    for (final piece in ['Серый', 'Обычный']) {
      expect(colours[piece], said, reason: piece);
    }
  });

  /// «в истории и сводке в строке после пикера сделай вопрос со стрелкой
  /// другим цветом», at last «верни обычный цвет промпта, но сделай жирным»
  /// (the owner, 2026-11-13): so the field draws it with no colours of the
  /// Conversation's.
  testWidgets("a picker answer's questions bold, all in the message's "
      'colour', (tester) async {
    final (:text, :colours, :weights) = await pickerAnswer(tester);
    // A ` / ` between two, where the helper glues them with «; »: «этот же
    // знак можно использовать и при склеивании данных от пикера» (the
    // owner, 2026-11-28).
    expect(text, 'Цвет → Серый / Вес → Обычный');
    final words = consoleTheme(Brightness.dark).foreground;
    for (final piece in ['Цвет →', 'Вес →', 'Серый', 'Обычный']) {
      expect(colours[piece], words, reason: piece);
    }
    final paint = MdPaint.of(
      tester.element(find.byKey(const ValueKey('session-words-ask'))),
    );
    expect(colours['/'], paint.marker.color, reason: 'quiet');
    final bold = paint.bold.fontWeight;
    expect(weights['Цвет →'], bold);
    expect(weights['Вес →'], bold);
    expect(weights['Серый'], isNot(bold));
    expect(weights['Обычный'], isNot(bold));
    expect(weights['/'], isNot(bold));
  });

  /// «дай отдельный цвет "Сейчас"», and then «пусть Сейчас будет цветом
  /// как сейчас Задача, Промпт как Сейчас, а Задача как Промпт. при этом
  /// сами заголовки пусть будут как сейчас заголовок Сейчас», «подписи
  /// сделай цветом Задачи», and «снова меняем: тексты Сейчас и Задача как
  /// сейчас Промпт, а Промпт как Сейчас» (the owner, 2026-11-09); of the
  /// answers' boxes, «дай им цвет Промпта» (2026-11-10).
  /// «цвета у сводки делаем серыми всегда. не используем палитру раздела»
  /// (the owner, 2026-11-11): before, the step and the task wore the words
  /// of the section's heading, the message the row's name's. Then «сделай
  /// сводку тем же шрифтом, что и консоль. только размер сохрани как
  /// сейчас», «цвет текста как сейчас в консоли. но Промпт жирным»,
  /// «подписи консольным серым».
  testWidgets("the field in the console's type, History's signs and "
      'colours', (tester) async {
    await pump(
      tester,
      session(
        project,
        summary: SessionSummary(
          overall: 'the console field',
          ask: 'merge it',
          answers: [
            SessionAnswer(text: 'Done.', at: now),
            SessionAnswer(text: 'Checked.', at: now),
          ],
          at: now,
        ),
      ),
    );
    TextStyle style(String key) =>
        tester.widget<Text>(find.byKey(ValueKey(key))).style!;
    final console = consoleTheme(Brightness.dark);
    // «убери подписи, поставить значки. цвет, как в истории» (the owner,
    // 2026-11-12): the task in its green.
    final colours = {
      'overall': consoleAccent(Brightness.dark),
      'ask': console.foreground,
    };
    for (final line in ['overall', 'ask']) {
      expect(style('session-words-$line').color, colours[line], reason: line);
      expect(
        style('session-words-$line').fontFamily,
        consoleTextStyle.fontFamily,
        reason: line,
      );
      // At the console's size, as History: «размер шрифта тоже» (the
      // owner, 2026-11-26).
      expect(
        style('session-words-$line').fontSize,
        consoleTextStyle.fontSize,
        reason: line,
      );
    }
    // On a ground of its own rather than bold: «убери жирный у промпта.
    // выдели его фоном как делает claude» (the owner, 2026-11-11).
    expect(style('session-words-ask').fontWeight, consoleTextStyle.fontWeight);
    // Not bold: «у задачи убери жирный» (the owner, 2026-11-26), where
    // «у задачи вся строка жирным» stood.
    expect(
      style('session-words-overall').fontWeight,
      consoleTextStyle.fontWeight,
    );
    expect(
      style('session-words-answers').color,
      console.foreground,
      reason: 'the answers in the message\'s colour',
    );
    final signs = {'overall': '◆', 'ask': '❯', 'answer': '⏺'};
    for (final MapEntry(key: line, value: sign) in signs.entries) {
      final mark = find.byKey(ValueKey('session-words-$line-mark'));
      expect(tester.widget<Text>(mark).data, sign, reason: line);
      expect(
        style('session-words-$line-mark').color,
        colours[line] ?? console.foreground,
        reason: line,
      );
      expect(
        style('session-words-$line-time').color,
        claudeTheme(Brightness.dark).inactive,
        reason: '$line, in History\'s grey',
      );
    }
    // The answers' ⏺ in its text form, as History's grid draws it, not the
    // colour emoji square.
    final fallback = style('session-words-answer-mark').fontFamilyFallback!;
    expect(fallback, contains('Apple Symbols'));
    expect(
      fallback.indexOf('Apple Symbols'),
      lessThan(fallback.indexOf('Apple Color Emoji')),
    );
    expect(find.text('Task:'), findsNothing);
    expect(find.text('Now:'), findsNothing);
    expect(find.text('Prompt:'), findsNothing);
    expect(find.text('Answers:'), findsNothing);
  });

  /// «прогоняй тексты сводки через markdown как в файлах» (the owner,
  /// 2026-11-11): the marks gone, what they mark in the file view's ink.
  testWidgets('the field reads its lines as markdown, as a file is read', (
    tester,
  ) async {
    await pump(
      tester,
      session(
        project,
        summary: SessionSummary(
          overall: 'fixing **the** `field`',
          askBefore: '**earlier**',
          ask: 'merge *it*',
          at: now,
        ),
      ),
    );
    Text text(String line) =>
        tester.widget<Text>(find.byKey(ValueKey('session-words-$line')));
    String plain(String line) => text(line).textSpan!.toPlainText();
    TextSpan span(String line, String words) {
      TextSpan? found;
      text(line).textSpan!.visitChildren((child) {
        if (child is TextSpan && child.text == words) found = child;
        return found == null;
      });
      expect(found, isNotNull, reason: '«$words» in $line');
      return found!;
    }

    expect(plain('overall'), 'fixing the field');
    expect(
      span('overall', 'the').style?.fontWeight,
      consoleTextStyle.boldWeight,
    );
    expect(
      span('overall', 'field').style?.color,
      MdPaint(Brightness.dark).code.color,
    );
    expect(plain('ask'), 'earlier\nmerge it');
    expect(span('ask', 'it').style?.fontStyle, FontStyle.italic);

    await pump(
      tester,
      session(
        project,
        summary: SessionSummary(
          overall: '# The field\n\n- reads **marks**',
          at: now,
        ),
      ),
    );
    expect(plain('overall'), isNot(contains('#')));
    expect(plain('overall'), contains('The field'));
    expect(plain('overall'), contains('reads marks'));
    expect(plain('overall'), isNot(contains('*')));
  });

  // «в сводке ссылки не работают» (the owner, 2026-11-13): a link in the
  // field's lines opens with a Command-click, as History's do. Under the
  // mouse it is underlined, as in the console, and Command puts a hand over
  // it: «как консоль».
  testWidgets('a link in a line opens with a Command-click', (tester) async {
    await pump(
      tester,
      session(
        project,
        summary: SessionSummary(
          overall: 'see [the docs](https://a.b/docs) and `code`',
          ask: 'read https://c.d/ask now',
          at: now,
        ),
      ),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    MouseCursor? cursor() =>
        RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1);
    Text text(String line) =>
        tester.widget<Text>(find.byKey(ValueKey('session-words-$line')));
    TextSpan? span(String line, String words) {
      TextSpan? found;
      text(line).textSpan!.visitChildren((child) {
        if (child is TextSpan && child.text == words) found = child;
        return found == null;
      });
      return found;
    }

    // The middle of [words] in [line]'s text, on the screen.
    Offset middleOf(String line, String words) {
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.byKey(ValueKey('session-words-$line')),
          matching: find.byType(RichText),
        ),
      );
      final start = paragraph.text.toPlainText().indexOf(words);
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: start + words.length),
      );
      return paragraph.localToGlobal(boxes.first.toRect().center);
    }

    expect(text('overall').textSpan!.toPlainText(), 'see the docs and code');
    await mouse.addPointer(location: middleOf('overall', 'code'));
    await tester.pump();
    expect(
      span('overall', 'the docs')?.style?.decoration,
      isNot(TextDecoration.underline),
    );
    await mouse.moveTo(middleOf('overall', 'the docs'));
    await tester.pump();
    expect(
      span('overall', 'the docs')?.style?.decoration,
      TextDecoration.underline,
      reason: 'under the mouse, no Command',
    );
    expect(cursor(), isNot(SystemMouseCursors.click));

    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();
    expect(
      span('overall', 'the docs')?.style?.decoration,
      TextDecoration.underline,
    );
    expect(cursor(), SystemMouseCursors.click);

    await mouse.down(middleOf('overall', 'the docs'));
    await mouse.up();
    await tester.pump();
    expect(opened, [Uri.parse('https://a.b/docs')]);

    await mouse.moveTo(middleOf('overall', 'code'));
    await tester.pump();
    expect(
      span('overall', 'the docs')?.style?.decoration,
      isNot(TextDecoration.underline),
    );
    expect(cursor(), isNot(SystemMouseCursors.click));

    // The owner's message: an address written bare.
    await mouse.moveTo(middleOf('ask', 'c.d/ask'));
    await tester.pump();
    expect(
      span('ask', 'https://c.d/ask')?.style?.decoration,
      TextDecoration.underline,
    );
    await mouse.down(middleOf('ask', 'c.d/ask'));
    await mouse.up();
    await tester.pump();
    expect(opened.last, Uri.parse('https://c.d/ask'));

    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();
    expect(
      span('ask', 'https://c.d/ask')?.style?.decoration,
      TextDecoration.underline,
    );
    expect(cursor(), isNot(SystemMouseCursors.click));

    // Without Command a press opens nothing.
    await mouse.down(middleOf('overall', 'the docs'));
    await mouse.up();
    await tester.pump();
    expect(opened, hasLength(2));
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  // A path in backticks with a space before its first dot, which the
  // pattern does not take (the owner, 2026-11-24): the field shows it
  // without its backticks, and code's ink says where it begins and ends.
  testWidgets('a path with spaces in backticks opens whole from the field', (
    tester,
  ) async {
    File('$project/deck/Нужны ли ИИ.html').createSync(recursive: true);
    await pump(
      tester,
      session(
        project,
        summary: SessionSummary(
          overall: 'собрал `deck/Нужны ли ИИ.html` к докладу',
          at: now,
        ),
      ),
    );
    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: find.byKey(const ValueKey('session-words-overall')),
        matching: find.byType(RichText),
      ),
    );
    final start = paragraph.text.toPlainText().indexOf(' ли ') + 1;
    final at = paragraph.localToGlobal(
      paragraph
          .getBoxesForSelection(
            TextSelection(baseOffset: start, extentOffset: start + 2),
          )
          .first
          .toRect()
          .center,
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: at);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();
    await mouse.down(at);
    await mouse.up();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();

    expect(opened, [Uri.file('$project/deck/Нужны ли ИИ.html')]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  /// «почему я вижу в промпте строку <pasted_content>? что это такое?»
  /// (the owner, 2026-11-11): Claude Code hands a pasted text on between
  /// two lines of its own tags, which the message leaves out. A table stays
  /// as written, as Claude Code shows it: «тогда таблицы тоже не рисуй.
  /// пусть будет как в claude».
  testWidgets('a pasted table stays as written, without the paste\'s tags', (
    tester,
  ) async {
    await pump(
      tester,
      session(
        project,
        summary: SessionSummary(
          ask:
              'проверка:\n\n<pasted_content id="25f1">\n'
              '| Вид | Кадр |\n|-----|------|\n| текст | 124 мс |\n'
              '</pasted_content id="25f1">',
          at: now,
        ),
      ),
    );
    final ask = find.byKey(const ValueKey('session-words-ask'));
    final plain = tester.widget<Text>(ask).textSpan!.toPlainText();
    // Four lines, cut short: on one line, its lines a ` / ` apart.
    expect(
      plain,
      'проверка: / | Вид | Кадр | / |-----|------| / | текст | 124 мс |',
    );
    expect(plain, isNot(contains('┌')));
  });

  /// «выдели его фоном как делает claude. но промпты между собой фоном не
  /// объединяй. пусть будет видно, что это разные промпты» (the owner,
  /// 2026-11-11): each message on Claude Code's ground for the owner's
  /// words, its paragraphs on one, the field's own between two messages.
  testWidgets('each message on a ground of its own', (tester) async {
    await pump(
      tester,
      session(
        project,
        summary: SessionSummary(
          askBefore: 'первый',
          ask: 'третий\n\nабзац',
          at: now,
        ),
      ),
    );
    final ask = find.byKey(const ValueKey('session-words-ask'));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(ask));
    await tester.pump();
    expect(
      tester.widget<Text>(ask).textSpan!.toPlainText(),
      'первый\nтретий\n\nабзац',
    );
    final grounds = [
      for (var i = 0; i < 2; i++)
        find.byKey(ValueKey('session-words-ask-ground-$i')),
    ];
    for (final ground in grounds) {
      expect(ground, findsOneWidget);
      expect(
        (tester.widget<DecoratedBox>(ground).decoration as BoxDecoration).color,
        const Color.fromARGB(255, 55, 55, 55),
        reason: "Claude Code's userMessageBackground in its dark theme",
      );
    }
    expect(
      find.byKey(const ValueKey('session-words-ask-ground-2')),
      findsNothing,
    );
    // One block, no gap between two: «в промптах в сводке убери
    // разделение между промптами - пусть идут цельным блоком» (the owner,
    // 2026-11-16).
    for (var i = 1; i < 2; i++) {
      expect(
        tester.getTopLeft(grounds[i]).dy,
        lessThanOrEqualTo(tester.getBottomLeft(grounds[i - 1]).dy),
        reason: 'message ${i - 1} right on $i',
      );
    }
    // The last one holds both its paragraphs, and the text sits on them.
    final line = tester.getSize(grounds[0]).height;
    expect(tester.getSize(grounds[1]).height, greaterThan(line * 1.5));
    expect(tester.getTopLeft(grounds[0]).dy, tester.getTopLeft(ask).dy);
    expect(tester.getBottomLeft(grounds[1]).dy, tester.getBottomLeft(ask).dy);
    await mouse.removePointer();
  });

  /// «у промптов - время у каждого. и фон у промптов как в истории -
  /// выделяется все строка со значком и временем; соответственно цвет
  /// времени такой же как в истории» (the owner in TODO.md, 2026-11-13):
  /// each message its sign and its time by its first line, on a ground
  /// across the field with them; the oldest one a book kept no time for has
  /// none.
  testWidgets('each message its sign and time on a ground across the line', (
    tester,
  ) async {
    final first = DateTime.utc(2026, 11, 6, 14, 1);
    await pump(
      tester,
      session(
        project,
        summary: SessionSummary(
          askBefore: 'нулевой\u001Eпервый',
          askBeforeAt: [first],
          ask: 'третий',
          askAt: now,
          at: now,
        ),
      ),
    );
    final field = find.byKey(const ValueKey('session-words'));
    final words = AppLocalizations.of(tester.element(field))!;
    expect(
      find.byKey(const ValueKey('session-words-ask-time-0')),
      findsNothing,
    );
    final times = [
      find.byKey(const ValueKey('session-words-ask-time-1')),
      find.byKey(const ValueKey('session-words-ask-time')),
    ];
    expect(
      [for (final time in times) tester.widget<Text>(time).data],
      [
        for (final at in [first, now]) formatClockTime(words, at),
      ],
    );
    final marks = [
      for (var i = 0; i < 2; i++)
        find.byKey(ValueKey('session-words-ask-mark-$i')),
      find.byKey(const ValueKey('session-words-ask-mark')),
    ];
    for (final mark in marks) {
      expect(tester.widget<Text>(mark).data, '❯');
    }
    for (var i = 0; i < 3; i++) {
      final ground = find.byKey(ValueKey('session-words-ask-ground-$i'));
      final mark = marks[i];
      // Its sign and its time on its first line, its ground across the
      // field with them.
      expect(tester.getTopLeft(mark).dy, tester.getTopLeft(ground).dy);
      expect(tester.getTopLeft(ground).dx, tester.getTopLeft(field).dx);
      expect(tester.getTopRight(ground).dx, tester.getTopRight(field).dx);
      if (i > 0) {
        expect(
          tester.getTopLeft(times[i - 1]).dy,
          tester.getTopLeft(ground).dy,
        );
        expect(
          tester.widget<Text>(times[i - 1]).style?.color,
          claudeTheme(Brightness.dark).inactive,
        );
      }
    }
  });

  /// Its own words naming the tag stay: only a line of the tag alone goes.
  testWidgets('a task that names the tag keeps it', (tester) async {
    await pump(
      tester,
      session(
        project,
        summary: SessionSummary(overall: 'the <pasted_content> tags', at: now),
      ),
    );
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('session-words-overall')))
          .textSpan!
          .toPlainText(),
      'the <pasted_content> tags',
    );
  });

  /// A message the field folds is cut where its words are, not where its
  /// marks were: no `**` left at the cut.
  testWidgets('a folded message keeps no marks at its cut', (tester) async {
    await pump(
      tester,
      session(
        project,
        summary: SessionSummary(
          ask: '**${List.filled(200, 'word').join(' ')}** and *more*',
          at: now,
        ),
      ),
    );
    final plain = tester
        .widget<Text>(find.byKey(const ValueKey('session-words-ask')))
        .textSpan!
        .toPlainText();
    expect(plain, endsWith('…'));
    expect(plain, isNot(contains('*')));
    expect(plain, startsWith('word word'));
  });

  /// The owner's word of 2026-11-06: «можешь вместо двойных переводов
  /// строки сделать пробел между абзацами, как сейчас в коммитах?».
  /// Half a line since: «исключение: в сводке везде отступы между абзацами
  /// в 0.5 от высоты строки» (the owner, 2026-11-16).
  testWidgets('the paragraphs of the owner\'s message stand apart by half '
      'a line', (tester) async {
    Future<double> height(String ask) async {
      await pump(
        tester,
        session(
          project,
          summary: SessionSummary(ask: ask, at: now),
        ),
      );
      return tester
          .getSize(find.byKey(const ValueKey('session-words-ask')))
          .height;
    }

    final one = await height('один');
    final two = await height('один\nдва');
    final apart = await height('один\n\nдва');
    final line = two - one;
    expect(
      apart - two,
      moreOrLessEquals(line * SessionWordsField.paragraphGap, epsilon: 0.5),
    );
    expect(
      tester
          .widget<RichText>(
            find.descendant(
              of: find.byKey(const ValueKey('session-words-ask')),
              matching: find.byType(RichText),
            ),
          )
          .text
          .toPlainText(),
      'один\n\nдва',
    );
  });

  /// «последний промпт всегда показывай с начала, если не вмещается,
  /// обрезай с конца. если перед ним есть другие, то показывай от
  /// предыдущих, сколько влезет» (the owner, 2026-11-10). A message cut
  /// where a line of its own ends still says it goes on: «сейчас в сессии
  /// saqlume-2 промпт из 4-х строк. показываются три, но троеточия нет»
  /// (2026-11-06).
  testWidgets('the latest message shows from its start, the ones before it '
      'a line each', (tester) async {
    final ask = find.byKey(const ValueKey('session-words-ask'));
    String shown() => tester
        .widget<RichText>(
          find.descendant(of: ask, matching: find.byType(RichText)),
        )
        .text
        .toPlainText();
    Future<void> say(String text, {String? before, bool low = false}) => pump(
      tester,
      session(
        project,
        summary: SessionSummary(ask: text, askBefore: before, at: now),
      ),
      low: low,
    );

    // Three lines: «у промптов в сводке ограничение сделай 3 строки» (the
    // owner, 2026-11-27); five from 2026-11-13, three before.
    // Cut short, on one line, its lines a ` / ` apart: «в многострочных
    // промптах, если они сокращаются - склеивай строки предварительно
    // в одну строку через /» (the owner, 2026-11-28). It showed its first
    // three lines before.
    await say('один\nдва\nтри\nчетыре');
    expect(shown(), 'один / два / три / четыре');

    // The paragraphs' gap is not a line of text: «в данном случае было бы
    // лучше оставить третью строку и на ней многоточие».
    await say('а\nб\n\nв');
    expect(shown(), 'а\nб\n\nв');
    await say('а\nб\n\nв\nг');
    expect(shown(), 'а / б / в / г', reason: 'the paragraphs a / apart too');

    await say('один\nдва\nтри');
    expect(shown(), 'один\nдва\nтри', reason: 'nothing cut, nothing added');
    final three = tester.getSize(ask).height;

    // A line too long for the width is cut where the third line ends.
    final long = List.filled(60, 'слово').join(' ');
    await say(long);
    expect(shown(), endsWith('…'));
    // Laid out at the field's width as a file is, its wraps line breaks.
    expect(
      long,
      startsWith(
        shown().substring(0, shown().length - 1).replaceAll('\n', ' '),
      ),
    );
    expect(tester.getSize(ask).height, three);

    // Several messages, each from its start: «если промптов несколько, то
    // одна строка на промпт. если больше 3-х, то у верхнего в начале
    // многоточие. если два, то первому одна строка, второму две. если
    // второй вмещается на одну, то первому две или одна, второму одна»
    // (the owner, 2026-11-12). The lines left over go to the latest as it
    // needs them, then up.
    // Cut short, each on one line.
    await say('последний', before: 'первый\nвторой\nтретий');
    expect(shown(), 'первый / второй / третий\nпоследний');
    await say('последний', before: 'прежний');
    expect(shown(), 'прежний\nпоследний');
    await say('один\nдва', before: 'первый\nвторой');
    expect(shown(), 'первый / второй\nодин / два');
    await say('один', before: 'первый\nвторой');
    expect(shown(), 'первый\nвторой\nодин', reason: 'nothing cut');
    await say('один\nдва\nтри\nчетыре', before: 'прежний');
    expect(shown(), 'прежний\nодин / два / три / четыре');
    // On one line and still too long, the latest takes the lines left.
    final words = List.filled(30, 'слово').join(' ');
    await say('$words\nконец', before: 'первый\nвторой');
    expect(shown(), startsWith('первый / второй\nслово слово'));
    expect(shown(), endsWith('…'));
    expect(shown(), isNot(contains('конец')));

    // A line each first, from the latest up, as many as there are lines.
    await say('третий\nабзац', before: 'первый\u001Eвторой\nещё');
    expect(shown(), 'первый\nвторой / ещё\nтретий / абзац');
    await say('третий', before: 'первый\u001Eвторой');
    expect(shown(), 'первый\nвторой\nтретий');
    await say('в', before: 'а\u001Eб');
    expect(shown(), 'а\nб\nв');
    await say('е', before: 'а\u001Eб\u001Eв\u001Eг\u001Eд');
    // The ellipsis hangs in the cell before the words, between the sign
    // and them, the words where they stand shown whole: «первая строка
    // (с ...) не совпадает по позиции с этой же строкой в открытом
    // промпте» (the owner, 2026-11-16).
    expect(shown(), 'г\nд\nе');
    final hanging = find.byKey(
      const ValueKey('session-words-ask-ground-before'),
    );
    expect(tester.widget<Text>(hanging).data, '…');
    final drawn = find.descendant(of: ask, matching: find.byType(RichText));
    final cell = tester
        .renderObject<RenderParagraph>(drawn)
        .getOffsetForCaret(const TextPosition(offset: 1), Rect.zero)
        .dx;
    expect(
      tester.getTopLeft(hanging).dx,
      moreOrLessEquals(tester.getTopLeft(drawn).dx - cell, epsilon: 0.01),
    );
    expect(tester.getTopLeft(hanging).dy, tester.getTopLeft(drawn).dy);
    expect(
      find.byKey(const ValueKey('session-words-ask-ground-2')),
      findsOneWidget,
      reason: 'each shown on its ground',
    );
    expect(
      find.byKey(const ValueKey('session-words-ask-ground-3')),
      findsNothing,
    );
    expect(
      tester.getSize(ask).height,
      three,
      reason: 'three lines, one block with no gaps',
    );

    // Nothing shows them whole under the pointer: «тултипы нигде не нужы»
    // (the owner, 2026-11-28). They showed over the console from
    // 2026-11-13, as an answer did.
    await say(
      'один\nдва\nтри\nчетыре\nпять\nшесть',
      before: 'прежний\nвторая строка',
      low: true,
    );
    final folded = shown();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(ask));
    await tester.pump(const Duration(milliseconds: 700));
    expect(shown(), folded);
    expect(find.byKey(const ValueKey('session-words-answer')), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('session-words')),
        matching: find.byType(Tooltip),
      ),
      findsNothing,
      reason: 'the line of state under it has its own',
    );
  });

  /// «ответов: 3» from the second answer on, under the owner's messages,
  /// and a press on it asks for the first of them on the page: «и потом:
  /// "ответов: 3" (если их больше одного). при нажатии на ответы
  /// переместить на первый ответ» (the owner, 2026-11-28). A box each,
  /// opening its answer under the pointer, before: «возможно это будет ряд
  /// блоков: [ответ 1], [ответ 2], [ответ 3]. при наведении каждый
  /// раскрывается. если ответ один и он в конце, то я его вижу в консоли, и
  /// строка не нужна» (2026-11-09).
  testWidgets('how many answers there are, from the second on, a press '
      'asking for the first', (tester) async {
    final first = SessionAnswer(text: 'Сделал первое.', at: now);
    final second = SessionAnswer(
      text: 'Проверка прошла.\n\nВливать?',
      at: now.add(const Duration(minutes: 1)),
    );
    final asked = <ConversationShow>[];
    Future<void> answered(List<SessionAnswer> answers) => pump(
      tester,
      session(
        project,
        summary: SessionSummary(
          overall: 'the console field',
          ask: 'merge it',
          answers: answers,
          at: now,
        ),
      ),
      onShow: asked.add,
    );
    final mark = find.byKey(const ValueKey('session-words-answer-mark'));
    final count = find.byKey(const ValueKey('session-words-answers'));

    await answered([first]);
    expect(mark, findsNothing, reason: 'one answer is the console\'s last');
    expect(count, findsNothing);

    await answered([first, second]);
    expect(mark, findsOneWidget);
    expect(tester.widget<Text>(count).data, 'answers: 2');
    double top(String name) =>
        tester.getTopLeft(find.byKey(ValueKey('session-words-$name-mark'))).dy;
    expect(top('answer'), greaterThan(top('ask')));
    // The latest answer's time.
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('session-words-answer-time')))
          .data,
      formatClockTime(lookupAppLocalizations(const Locale('en')), second.at),
    );

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(count));
    await tester.pump(const Duration(milliseconds: 700));
    expect(
      RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
      SystemMouseCursors.click,
    );
    expect(find.byKey(const ValueKey('session-words-answer')), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('session-words')),
        matching: find.byType(Tooltip),
      ),
      findsNothing,
      reason: 'the line of state under it has its own',
    );
    await tester.tap(count);
    await tester.pump();
    expect(asked, [ConversationShow.answers]);

    // The words take the press, not the line: right of them, nothing.
    await tester.tapAt(tester.getRect(count).centerRight + const Offset(40, 0));
    await tester.pump();
    expect(asked, [ConversationShow.answers]);
  });

  // «в сводке беседы Задачу и Промпты сделай ссылками» (the owner,
  // 2026-11-29): a click on their words shows their entry on the page.
  testWidgets('a click on the task or a message asks the page for it', (
    tester,
  ) async {
    final asked = <ConversationShow>[];
    await pump(
      tester,
      session(
        project,
        summary: SessionSummary(
          overall: 'the console field',
          askBefore: 'нулевой\u001Eпервый',
          ask: 'второй',
          at: now,
        ),
      ),
      onShow: asked.add,
    );
    final task = find.byKey(const ValueKey('session-words-overall'));
    final asks = find.byKey(const ValueKey('session-words-ask'));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getTopLeft(task) + const Offset(8, 6));
    await tester.pump();
    expect(
      RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
      SystemMouseCursors.click,
    );

    await tester.tapAt(
      tester.getTopLeft(task) + const Offset(8, 6),
      kind: PointerDeviceKind.mouse,
    );
    expect(asked, [ConversationShow.task]);

    // The messages a line each, the oldest first.
    final top = tester.getTopLeft(asks);
    final line = tester.getSize(asks).height / 3;
    for (final index in [0, 2, 1]) {
      await tester.tapAt(
        top + Offset(8, (index + 0.5) * line),
        kind: PointerDeviceKind.mouse,
      );
    }
    expect(asked.skip(1), [
      const ConversationShow.prompt(2),
      const ConversationShow.prompt(),
      const ConversationShow.prompt(1),
    ]);

    // Right of the words, nothing.
    await tester.tapAt(
      Offset(tester.getRect(task).right - 4, tester.getCenter(task).dy),
      kind: PointerDeviceKind.mouse,
    );
    expect(asked, hasLength(4));
  });

  /// «первой строкой над "Задачей" поместить задачу трекера с её
  /// состоянием и этапом. подобрать цвет из палитры. по нажатию открывать
  /// задачу» (the owner's task 80, 2026-12-04).
  group('a task the session holds', () {
    late List<String> opened;
    late List<String> turned;
    setUp(() {
      opened = [];
      turned = [];
    });

    const blue = Color(0xFF4C8DF6);

    /// A task's line, or an epic's ([epic]: no kind to turn), with the
    /// panel's pill of [state] and [stage].
    HeldTask held(
      int number,
      String title, {
      String? stage = 'Build',
      String state = 'in progress',
      TrackerTaskType? type = TrackerTaskType.feature,
      bool epic = false,
      Widget Function(Color colour)? stages,
    }) => (
      type: type,
      label: '#$number $title',
      state: state,
      pill: TrackerPill(words: state, colour: blue, stage: stage),
      open: () => opened.add('#$number'),
      turnType: epic ? null : () => turned.add('#$number'),
      stages: stages,
      epic: epic ? (project: project, number: number) : null,
    );

    TrackerPill pillOf(WidgetTester tester, int index) =>
        tester.widget<TrackerPill>(
          find.descendant(
            of: find.byKey(ValueKey('session-words-held-$index-state')),
            matching: find.byType(TrackerPill),
          ),
        );

    String words(WidgetTester tester, String key) =>
        tester.widget<Text>(find.byKey(ValueKey(key))).textSpan!.toPlainText();

    testWidgets('stands first, over the task, in the palette\'s sky, its '
        'state and stage where the times stand', (tester) async {
      await pump(
        tester,
        session(
          project,
          summary: SessionSummary(
            overall: 'the console field',
            ask: 'merge it',
            at: now,
          ),
        ),
        held: _Held([
          held(80, 'the header', state: 'waits for you'),
          held(12, 'the epic', stage: null, epic: true),
        ]),
      );

      final mark = find.byKey(const ValueKey('session-words-held-0-mark'));
      final line = find.byKey(const ValueKey('session-words-held-0'));
      final state = find.byKey(const ValueKey('session-words-held-0-state'));
      expect(words(tester, 'session-words-held-0'), '#80 the header');
      expect(pillOf(tester, 0).words, 'waits for you');
      expect(pillOf(tester, 0).stage, 'Build');
      expect(words(tester, 'session-words-held-1'), '#12 the epic');
      expect(pillOf(tester, 1).stage, isNull);

      // Each a row of the console's, the first right under the field's
      // rule, the task right under the last.
      final overall = find.byKey(const ValueKey('session-words-overall'));
      expect(
        tester.getTopLeft(mark).dy,
        tester
            .getBottomLeft(find.byKey(const ValueKey('session-words-rule')))
            .dy,
      );
      expect(
        tester.getTopLeft(overall).dy -
            tester
                .getBottomLeft(
                  find.byKey(const ValueKey('session-words-held-1')),
                )
                .dy,
        0,
      );
      // The words where the task's start, with a sign or none, the state at
      // the right edge where a time stands.
      expect(tester.getTopLeft(line).dx, tester.getTopLeft(overall).dx);
      expect(
        tester
            .getTopLeft(find.byKey(const ValueKey('session-words-held-1')))
            .dx,
        tester.getTopLeft(overall).dx,
      );
      expect(
        tester.getTopRight(state).dx,
        tester
            .getTopRight(find.byKey(const ValueKey('session-words-ask-time')))
            .dx,
      );

      // Sky from the palette, a feature's and a task's tab's (task 115);
      // the kind's sign in the palette's colour of its kind, as the panel
      // has it (task 126), not in the title's words.
      expect(trackerTaskPaint.hue, SectionHue.sky);
      // The line's words the palette's sky as is, the sign's (task 126).
      final sky = heldTaskWords(Brightness.dark);
      expect(sky, sectionHueColour(SectionHue.sky, Brightness.dark));
      expect(tester.widget<Text>(line).style!.color, sky);
      expect(
        tester
            .widget<AgentMark>(
              find.descendant(of: mark, matching: find.byType(AgentMark)),
            )
            .color,
        sectionHueColour(SectionHue.sky, Brightness.dark),
      );
      expect(sky, isNot(tester.widget<Text>(overall).style!.color));
    });

    // «в Беседе под Задачей помести информацию про этапы, как они сейчас
    // показываются в Задаче. только цвет возьми небесный, как у Задачи»
    // (the owner's task 115, 2026-12-05).
    testWidgets("a held task's stages stand under its line where its words "
        "start, in its sky; one with none has no line of them", (tester) async {
      await pump(
        tester,
        session(
          project,
          summary: SessionSummary(
            overall: 'the console field',
            ask: 'merge it',
            at: now,
          ),
        ),
        held: _Held([
          held(
            80,
            'the header',
            stages: (colour) => Text(
              'Plan › Build',
              key: const ValueKey('stages-80'),
              style: TextStyle(color: colour),
            ),
          ),
          held(81, 'the next'),
        ]),
      );
      final line = find.byKey(const ValueKey('session-words-held-0'));
      final stages = find.byKey(const ValueKey('session-words-held-0-stages'));
      final strip = find.byKey(const ValueKey('stages-80'));
      expect(find.descendant(of: stages, matching: strip), findsOneWidget);
      expect(tester.getTopLeft(strip).dx, tester.getTopLeft(line).dx);
      expect(
        tester.getTopLeft(strip).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(line).dy),
      );
      expect(
        tester
            .getTopLeft(find.byKey(const ValueKey('session-words-held-1')))
            .dy,
        greaterThanOrEqualTo(tester.getBottomLeft(strip).dy),
      );
      expect(
        tester.widget<Text>(strip).style!.color,
        heldTaskWords(Brightness.dark),
      );
      expect(
        find.byKey(const ValueKey('session-words-held-1-stages')),
        findsNothing,
      );
    });

    // «цвет значков задачи не соответствует тому, что в панели», «это
    // должны быть цвета из палитры», then «тогда оставляй как сейчас» (the
    // owner's task 126, 2026-12-05): in either theme a bug's sign in the
    // palette's red, the line and its stages in its sky as is, neither
    // brightened on the dark ground nor brought near it.
    for (final brightness in Brightness.values) {
      testWidgets("a held task wears the palette's colours as is in the "
          '${brightness.name} theme', (tester) async {
        await pump(
          tester,
          session(project),
          held: _Held([
            held(
              80,
              'the header',
              type: TrackerTaskType.bug,
              stages: (colour) => Text(
                'Plan › Build',
                key: const ValueKey('stages-80'),
                style: TextStyle(color: colour),
              ),
            ),
          ]),
          brightness: brightness,
        );
        final bug = find.byKey(const ValueKey('session-words-held-0-type-bug'));
        expect(Theme.of(tester.element(bug)).brightness, brightness);
        final sky = sectionHueColour(SectionHue.sky, brightness);
        expect(heldTaskWords(brightness), sky);
        expect(
          tester
              .widget<AgentMark>(
                find.descendant(of: bug, matching: find.byType(AgentMark)),
              )
              .color,
          sectionHueColour(SectionHue.red, brightness),
        );
        expect(
          tester
              .widget<Text>(find.byKey(const ValueKey('session-words-held-0')))
              .style!
              .color,
          sky,
        );
        expect(
          tester
              .widget<Text>(find.byKey(const ValueKey('stages-80')))
              .style!
              .color,
          sky,
        );
      });
    }

    testWidgets("a held task shows its kind's sign and a press turns its "
        'kind', (tester) async {
      await pump(
        tester,
        session(project),
        held: _Held([
          held(80, 'the header', type: TrackerTaskType.bug),
          held(81, 'the old one', type: null),
        ]),
        blank: true,
      );
      final bug = find.byKey(const ValueKey('session-words-held-0-type-bug'));
      expect(bug, findsOneWidget);
      // In the palette's red, as the panel has it: «это должны быть цвета
      // из палитры (и в панели тоже)» (the owner's task 126, 2026-12-05).
      final brightness = Theme.of(tester.element(bug)).brightness;
      final ink = tester
          .widget<AgentMark>(
            find.descendant(of: bug, matching: find.byType(AgentMark)),
          )
          .color;
      expect(ink, sectionHueColour(SectionHue.red, brightness));
      expect(ink, isNot(heldTaskWords(brightness)));
      // As large as the sign in its page's heading: «размер значков в шапке
      // Беседы сделать как в шапке задачи» (the owner's task 115,
      // 2026-12-05).
      expect(
        tester
            .widget<AgentMark>(
              find.descendant(of: bug, matching: find.byType(AgentMark)),
            )
            .size,
        trackerHeadingSignSize(ConsoleFont.of(tester.element(bug))),
      );
      // One with no kind yet: the feature's sign, dimmed, as its card has
      // it.
      expect(
        find.byKey(const ValueKey('session-words-held-1-type-none')),
        findsOneWidget,
      );
      // The sign stands where a line's sign does, in the label's column.
      expect(
        tester.getTopLeft(bug).dx,
        tester
            .getTopLeft(find.byKey(const ValueKey('session-words-held-0-mark')))
            .dx,
      );
      // In the column's first character, not across both: «сейчас значок
      // в шапке Беседы занимает 2 символа, а в шапке Задачи 1 символ» (the
      // owner's task 115, 2026-12-05).
      final column = tester.getRect(
        find.byKey(const ValueKey('session-words-held-0-mark')),
      );
      expect(tester.getSize(bug).width, closeTo(column.width / 2, 0.01));
      // Its box past the cell by its margin, not squeezed into it: drawn at
      // its own size, its ink the cell's width («сравни с ромбиком», the
      // same day).
      final mark = tester.getSize(
        find.descendant(of: bug, matching: find.byType(AgentMark)),
      );
      final side = trackerHeadingSignSize(ConsoleFont.of(tester.element(bug)));
      expect(mark, Size.square(side));
      expect(
        tester
            .getCenter(
              find.descendant(of: bug, matching: find.byType(AgentMark)),
            )
            .dx,
        closeTo(column.left + column.width / 4, 0.01),
      );

      await tester.tap(bug);
      await tester.pump();
      expect(turned, ['#80']);
      expect(opened, isEmpty, reason: 'the sign is no link to the tab');
    });

    testWidgets("an epic's and a release's line has no sign", (tester) async {
      await pump(
        tester,
        session(
          project,
          summary: SessionSummary(overall: 'the console field', at: now),
        ),
        held: _Held([held(12, 'the epic', type: null, epic: true)]),
      );
      final mark = find.byKey(const ValueKey('session-words-held-0-mark'));
      expect(mark, findsOneWidget);
      expect(
        find.descendant(of: mark, matching: find.byType(TrackerTypeSign)),
        findsNothing,
      );
      expect(
        find.descendant(of: mark, matching: find.byType(AgentMark)),
        findsNothing,
      );
      // Its column stays: the title where the others' words start.
      expect(
        tester
            .getTopLeft(find.byKey(const ValueKey('session-words-held-0')))
            .dx,
        tester
            .getTopLeft(find.byKey(const ValueKey('session-words-overall')))
            .dx,
      );
    });

    testWidgets('a waiting task has no exclamation mark', (tester) async {
      await pump(
        tester,
        session(project),
        held: _Held([
          held(80, 'the header', state: 'waits for you', stage: 'Acceptance'),
        ]),
        blank: true,
      );
      expect(find.text('!'), findsNothing);
      expect(find.textContaining('!'), findsNothing);
      expect(pillOf(tester, 0).words, 'waits for you');
    });

    testWidgets('the stage is cut first on a narrow line', (tester) async {
      await pump(
        tester,
        session(project),
        held: _Held([
          held(
            80,
            'the header',
            state: 'waits for you',
            stage:
                'Acceptance of the whole release by the owner, at length, '
                'with every one of its tasks read again and tried by hand',
          ),
        ]),
        blank: true,
      );
      expect(tester.takeException(), isNull);
      final state = find.byKey(const ValueKey('session-words-held-0-state'));
      // No more than its share of the line.
      expect(
        tester.getSize(state).width,
        lessThanOrEqualTo(800 * SessionWordsField.stateShare),
      );
      // The words whole, the stage cut with an ellipsis.
      final said = tester.renderObject<RenderParagraph>(
        find.descendant(of: state, matching: find.text('waits for you')),
      );
      expect(said.didExceedMaxLines, isFalse);
      final stage = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: state,
          matching: find.textContaining('Acceptance of the whole'),
        ),
      );
      expect(stage.didExceedMaxLines, isTrue);
      // The title keeps the rest.
      expect(words(tester, 'session-words-held-0'), '#80 the header');
    });

    testWidgets('a press on the title still opens the tab', (tester) async {
      await pump(
        tester,
        session(
          project,
          summary: SessionSummary(overall: 'the console field', at: now),
        ),
        held: _Held([held(80, 'the header'), held(81, 'the next')]),
      );
      final second = find.byKey(const ValueKey('session-words-held-1'));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getTopLeft(second) + const Offset(8, 6));
      await tester.pump();
      expect(
        RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
        SystemMouseCursors.click,
      );

      await tester.tapAt(
        tester.getTopLeft(second) + const Offset(8, 6),
        kind: PointerDeviceKind.mouse,
      );
      expect(opened, ['#81']);
      expect(turned, isEmpty, reason: 'the title turns no kind');

      // Its state is no link.
      await tester.tapAt(
        tester.getCenter(
          find.byKey(const ValueKey('session-words-held-0-state')),
        ),
        kind: PointerDeviceKind.mouse,
      );
      expect(opened, ['#81']);
    });

    testWidgets('its title reads as written, not as markdown', (tester) async {
      await pump(
        tester,
        session(project),
        held: _Held([held(80, r'the *header* of `a_b` [x](y) \ #1')]),
        blank: true,
      );
      expect(
        words(tester, 'session-words-held-0'),
        r'#80 the *header* of `a_b` [x](y) \ #1',
      );
    });

    testWidgets('it fills a field with nothing said, with no hint, and goes '
        'as the session lets it go', (tester) async {
      final tasks = _Held([held(80, 'the header')]);
      addTearDown(tasks.dispose);
      await pump(tester, session(project), held: tasks, blank: true);
      expect(words(tester, 'session-words-held-0'), '#80 the header');
      expect(find.byKey(const ValueKey('session-words-blank')), findsNothing);

      // Not blank: the field stands for the task alone too.
      await pump(tester, session(project), held: tasks);
      expect(words(tester, 'session-words-held-0'), '#80 the header');

      tasks.tasks = [held(80, 'the header, renamed')];
      await tester.pump();
      expect(words(tester, 'session-words-held-0'), '#80 the header, renamed');

      tasks.tasks = [];
      await tester.pump();
      expect(find.byKey(const ValueKey('session-words')), findsNothing);
      await pump(tester, session(project), held: tasks, blank: true);
      expect(find.byKey(const ValueKey('session-words-blank')), findsOneWidget);
    });
  });

  /// «кратко показать остальные задачи этой сессии — выполненные и
  /// снятые: номер и состояние, нажатие открывает вкладку задачи, при
  /// наведении — полное название» (the owner's task 182, 2026-12-08).
  group('the tasks the session closed', () {
    late List<int> opened;
    setUp(() => opened = []);

    ClosedTask closed(
      int number, {
      bool done = true,
      String? title,
      int? epic,
      String? of,
      VoidCallback? open,
    }) => (
      project: of ?? project,
      number: number,
      done: done,
      title: title ?? 'the task $number',
      open: open ?? () => opened.add(number),
      epic: epic == null ? null : (project: project, number: epic),
    );

    /// A line held: a task's, or an epic's ([epic]).
    HeldTask held(int number, {bool epic = false}) => (
      type: epic ? null : TrackerTaskType.feature,
      label: '#$number the ${epic ? 'epic' : 'task'} $number',
      state: 'in progress',
      pill: const SizedBox(width: 10, height: 10),
      open: () {},
      turnType: null,
      stages: null,
      epic: epic ? (project: project, number: number) : null,
    );

    Finder task(int number, {String? of}) =>
        find.byKey(ValueKey('session-words-closed-${of ?? project}#$number'));

    Finder line(int index) => find.byKey(ValueKey('session-words-held-$index'));

    String said(WidgetTester tester, int number, {String? of}) {
      final text = tester.widget<Text>(task(number, of: of));
      return text.data ?? text.textSpan!.toPlainText();
    }

    Future<void> show(WidgetTester tester, _Held held) async {
      addTearDown(held.dispose);
      await pump(
        tester,
        session(
          project,
          summary: SessionSummary(overall: 'the console field', at: now),
        ),
        held: held,
      );
    }

    /// «цвет - серый. галочка перед задачей, а не после» (the owner's task
    /// 182, 2026-12-08): the number was in its kind's colour, the sign after
    /// it in green or red.
    testWidgets('each the sign of how it ended before its number, both in '
        "the grey of what is quiet, in the order they closed", (tester) async {
      await show(
        tester,
        _Held([held(80)])
          ..closed = [closed(89), closed(118, done: false), closed(7)],
      );

      expect(
        [
          for (final number in [89, 118, 7]) said(tester, number),
        ],
        ['✓ #89', '✗ #118', '✓ #7'],
      );
      final grey = claudeTheme(Brightness.dark).inactive;
      for (final number in [89, 118, 7]) {
        expect(
          tester.widget<Text>(task(number)).style?.color,
          grey,
          reason: '#$number',
        );
      }
      // On one line, where the other lines' words start, in the order given.
      expect(tester.getTopLeft(task(89)).dx, tester.getTopLeft(line(0)).dx);
      expect(tester.getTopLeft(task(118)).dy, tester.getTopLeft(task(89)).dy);
      expect(
        tester.getTopLeft(task(118)).dx,
        greaterThan(tester.getTopRight(task(89)).dx),
      );
    });

    /// «выполненные задачи должны становиться или НАД работающими
    /// задачами, или сразу под строкой своего эпика» (the owner's task 182,
    /// 2026-12-08): they stood under the tasks held.
    testWidgets('with no epic named, over the tasks at work', (tester) async {
      await show(
        tester,
        _Held([held(80), held(81)])..closed = [closed(89), closed(90, epic: 7)],
      );

      final overall = find.byKey(const ValueKey('session-words-overall'));
      expect(tester.getBottomLeft(task(89)).dy, tester.getTopLeft(line(0)).dy);
      // The one of an epic the field does not name with them.
      expect(tester.getTopLeft(task(90)).dy, tester.getTopLeft(task(89)).dy);
      expect(
        tester.getTopLeft(line(1)).dy,
        greaterThan(tester.getTopLeft(line(0)).dy),
      );
      expect(tester.getTopLeft(overall).dy, tester.getBottomLeft(line(1)).dy);
      expect(
        find.byKey(const ValueKey('session-words-held-0-closed')),
        findsNothing,
      );
    });

    /// «(если они в эпике). если есть эпик, но задачи не в эпике, то они
    /// становятся НАД эпиком» (the owner's task 182, 2026-12-08).
    testWidgets('with an epic named, its own right under its line, before '
        'its tasks at work; the others over the epic', (tester) async {
      await show(
        tester,
        _Held([held(207, epic: true), held(208), held(209)])
          ..closed = [
            closed(182, epic: 207),
            closed(100),
            closed(118, done: false, epic: 207),
            closed(150, epic: 99),
          ],
      );

      // The others, over the epic, in the order they closed.
      for (final number in [100, 150]) {
        expect(
          tester.getBottomLeft(task(number)).dy,
          tester.getTopLeft(line(0)).dy,
          reason: '#$number',
        );
      }
      expect(
        tester.getTopLeft(task(150)).dx,
        greaterThan(tester.getTopRight(task(100)).dx),
      );
      // The epic's own, on a line right under its line, over its tasks.
      for (final number in [182, 118]) {
        expect(
          tester.getTopLeft(task(number)).dy,
          tester.getBottomLeft(line(0)).dy,
          reason: '#$number',
        );
        expect(
          tester.getBottomLeft(task(number)).dy,
          tester.getTopLeft(line(1)).dy,
          reason: '#$number',
        );
      }
      expect(
        tester.getTopLeft(task(118)).dx,
        greaterThan(tester.getTopRight(task(182)).dx),
      );
      expect(tester.getTopLeft(task(182)).dx, tester.getTopLeft(line(0)).dx);
      expect(said(tester, 118), '✗ #118');
    });

    /// Two projects' tasks may have one number: each is its own.
    testWidgets('two of one number from two projects, each shown and '
        'pressed on its own', (tester) async {
      final pressed = <String>[];
      await show(
        tester,
        _Held([held(80)])
          ..closed = [
            closed(89, of: '/a', open: () => pressed.add('/a')),
            closed(89, of: '/b', done: false, open: () => pressed.add('/b')),
          ],
      );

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
      final held = _Held(const [])
        ..closed = [closed(89, title: 'Pay by card'), closed(118, done: false)];
      addTearDown(held.dispose);
      await pump(tester, session(project), held: held);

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

    testWidgets('many wrap to the next line', (tester) async {
      final held = _Held(const [])
        ..closed = [
          for (var number = 100; number < 160; number++) closed(number),
        ];
      addTearDown(held.dispose);
      await pump(tester, session(project), held: held);

      final first = tester.getTopLeft(task(100));
      final last = tester.getTopLeft(task(159));
      expect(last.dy, greaterThan(first.dy));
      expect(tester.getTopLeft(task(159)).dx, lessThan(800));
      // A line starts where the first did.
      final starts = {
        for (var number = 100; number < 160; number++)
          tester.getTopLeft(task(number)).dx,
      };
      expect(starts.reduce((a, b) => a < b ? a : b), first.dx);
    });

    testWidgets('none, no line; it fills a field with nothing said', (
      tester,
    ) async {
      final held = _Held(const []);
      addTearDown(held.dispose);
      await pump(tester, session(project), held: held, blank: true);
      expect(find.byKey(const ValueKey('session-words-closed')), findsNothing);
      expect(find.byKey(const ValueKey('session-words-blank')), findsOneWidget);

      held.closed = [closed(89)];
      await tester.pump();
      expect(task(89), findsOneWidget);
      expect(find.byKey(const ValueKey('session-words-blank')), findsNothing);

      // Not blank: the field stands for them alone too.
      await pump(tester, session(project), held: held);
      expect(task(89), findsOneWidget);
    });
  });

  /// In Russian, as the owner wrote it.
  testWidgets('«ответов: 3» in Russian', (tester) async {
    await pump(
      tester,
      session(
        project,
        summary: SessionSummary(
          ask: 'merge it',
          answers: [
            for (var minute = 0; minute < 3; minute++)
              SessionAnswer(
                text: 'ответ $minute',
                at: now.add(Duration(minutes: minute)),
              ),
          ],
          at: now,
        ),
      ),
      locale: const Locale('ru'),
    );
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('session-words-answers')))
          .data,
      'ответов: 3',
    );
  });

  testWidgets('outside git, no branch', (tester) async {
    final plain = Directory('${root.path}/plain')..createSync();
    await pump(tester, session(plain.resolveSymbolicLinksSync()));

    expect(heading(tester), 'panel  ·  working 3 min  ·  plain');
  });
}

/// The tasks a session holds, as the window's tracker would tell them.
final class _Held extends ChangeNotifier implements HeldTasks {
  _Held(this._tasks);

  List<HeldTask> _tasks;

  @override
  List<HeldTask> get tasks => _tasks;

  set tasks(List<HeldTask> tasks) {
    _tasks = tasks;
    notifyListeners();
  }

  List<ClosedTask> _closed = const [];

  @override
  List<ClosedTask> get closed => _closed;

  set closed(List<ClosedTask> closed) {
    _closed = closed;
    notifyListeners();
  }

  @override
  List<MdTaskFolder> get folders => const [];

  @override
  Future<void>? get foldersPending => null;
}

final class _Opener implements LinkOpener {
  _Opener(this.opened);

  final List<Uri> opened;

  @override
  Future<bool> open(Uri target) async {
    opened.add(target);
    return true;
  }

  @override
  Future<bool> select(String path) async => true;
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
