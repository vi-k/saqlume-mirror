import 'dart:async';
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
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/console/console_palette.dart'
    show consoleAccent, consoleTextStyle, consoleTheme, panelGround;
import 'package:saqlume/console/conversation_view.dart' show ConversationShow;
import 'package:saqlume/console/drawer_colour.dart' show DrawerColour;
import 'package:saqlume/console/held_header.dart';
import 'package:saqlume/console/held_plates.dart'
    show HeldLinePlate, heldPlatePaint;
import 'package:saqlume/console/held_view.dart';
import 'package:saqlume/console/session_heading.dart';
import 'package:saqlume/console/session_words.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/context_window.dart';
import 'package:saqlume/core/model/routine_task.dart' show RoutineKind;
import 'package:saqlume/core/model/settings.dart' show SectionColourEntry;
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/markdown/md_glyphs.dart' show MdFrameInks, MdPaint;
import 'package:saqlume/markdown/md_grid_view.dart' show MdTaskFolder;
import 'package:saqlume/panel/block_arrangement.dart' show CompactBlockKind;
import 'package:saqlume/panel/block_colour.dart' show BlockColoursScope;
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
import 'package:saqlume/todo/todo_row_parts.dart' show todoMarkWidth;
import 'package:saqlume/tracker/tracker_model.dart'
    show TrackerItem, TrackerStageMark, TrackerStatus, TrackerTypeKey;
import 'package:saqlume/tracker/tracker_pill.dart';
import 'package:saqlume/tracker/tracker_row_parts.dart'
    show TrackerTypeSign, trackerQuiet;
import 'package:saqlume/tracker/tracker_stage_pills.dart'
    show TrackerStageCells, TrackerStagePills, trackerStageGap;

import '../support/selected_words.dart';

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
    HeldView heldView = HeldView.full,
    ValueChanged<HeldView>? onHeldView,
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
        heldView: heldView,
        onHeldView: onHeldView,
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
    HeldView heldView = HeldView.full,
    ValueChanged<HeldView>? onHeldView,
    Locale locale = const Locale('en'),
    MdFrameInks? inks,
    Brightness brightness = Brightness.dark,
    double width = 800,
    Map<CompactBlockKind, DrawerColour>? colours,
    bool scrolls = false,
  }) async {
    Widget field = SessionHeadingScope(
      heading: heading ?? SessionHeading.initial,
      child: _maybeCards(
        cards,
        both(
          session,
          selection: selection,
          onShow: onShow,
          held: held,
          heldView: heldView,
          onHeldView: onHeldView,
          inks: inks,
        ),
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

  /// The name went to the line of state (the owner, 2026-11-09), and the
  /// line that parted it from the lines under it went with it: the field
  /// is what was said, and nothing when nothing was.
  testWidgets('the field stands whether anything is said or not', (
    tester,
  ) async {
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
    // On the side panels' ground: «цвет фона сводки - как у панелей»
    // (2026-11-13).
    final console = consoleTheme(Brightness.dark);
    final outer =
        tester.widget<DecoratedBox>(field).decoration as BoxDecoration;
    expect(outer.color, panelGround(Brightness.dark));
    expect(outer.color, isNot(console.background));
    expect(outer.border, isNull, reason: 'no line drawn');
    expect(
      find.byKey(const ValueKey('session-words-rule')),
      findsNothing,
      reason: "History's line stands over it, not a rule of its own",
    );

    // Nothing said, it stands all the same, saying so: «чтобы она
    // показывалась даже, если пустая» (the owner, 2026-11-28).
    await pump(tester, session(project));
    expect(field, findsOneWidget, reason: 'nothing said');
    expect(find.byKey(const ValueKey('session-words-blank')), findsOneWidget);
    expect(find.byKey(const ValueKey('session-status')), findsOneWidget);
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

    // A command is drawn with a word joiner after its slash, so that a
    // line never breaks inside it (the owner's task 257); what is copied
    // is what was written.
    // A message cut short before a command ends on its last word and the
    // ellipsis: the zero width space before the command is no word, and
    // went with the space into what was drawn and copied (review of task
    // 257, round 2).
    testWidgets('a message cut short before a command ends on a word', (
      tester,
    ) async {
      final ask = find.byKey(const ValueKey('session-words-ask'));
      const said =
          'сначала проверь все места, где команда рвётся, потом запусти '
          '/handoff-review после этого закрой сессию и отчитайся владельцу '
          'коротко и по делу, без лишних слов';
      var seen = 0;
      for (var width = 400.0; width < 480; width += 2) {
        await pump(
          tester,
          session(
            project,
            summary: SessionSummary(ask: said, at: now),
          ),
          selection: selection,
          width: width,
        );
        final shown = tester
            .widget<RichText>(
              find.descendant(of: ask, matching: find.byType(RichText)),
            )
            .text
            .toPlainText();
        expect(shown, isNot(contains('$breakBefore…')), reason: '$width');
        expect(shown, isNot(contains(' …')), reason: '$width: $shown');
        if (!RegExp('запусти[ $breakBefore]*…\$').hasMatch(shown)) continue;
        expect(shown, endsWith('запусти…'), reason: '$width');
        seen++;
        final words = tester.getRect(ask);
        await drag(
          tester,
          words.topLeft + const Offset(1, 2),
          words.bottomRight - const Offset(1, 2),
        );
        expect(selection.text, isNot(contains(breakBefore)), reason: '$width');
        expect(selection.text, isNotEmpty);
        selection.letGo();
        await tester.pump();
      }
      expect(seen, greaterThan(0), reason: 'cut after «запусти»');
    });

    testWidgets('copies each line on a line of its own', (tester) async {
      await pump(
        tester,
        session(
          project,
          summary: SessionSummary(
            overall: 'чиню панель',
            overallAt: now.subtract(const Duration(hours: 1)),
            ask: 'напиши тест',
            at: now,
          ),
        ),
        selection: selection,
      );
      Rect line(String name) =>
          tester.getRect(find.byKey(ValueKey('session-words-$name')));
      final from = line('overall').topLeft + const Offset(1, 2);
      final to = line('ask').bottomRight - const Offset(1, 2);
      await drag(tester, from, to);
      expect(selection.text, 'чиню панель\nнапиши тест');
      await drag(tester, to, from);
      expect(selection.text, 'чиню панель\nнапиши тест');
    });

    testWidgets('copies a command without its joiner', (tester) async {
      await pump(
        tester,
        session(
          project,
          summary: SessionSummary(overall: 'зову /handoff', at: now),
        ),
        selection: selection,
      );
      final overall = find.byKey(const ValueKey('session-words-overall'));
      final drawn = tester
          .renderObject<RenderParagraph>(
            find.descendant(of: overall, matching: find.byType(RichText)),
          )
          .text
          .toPlainText();
      expect(drawn, 'зову \u200B/\u2060handoff');
      final line = tester.getRect(overall);
      await drag(
        tester,
        line.centerLeft + const Offset(1, 0),
        line.centerRight - const Offset(1, 0),
      );
      expect(selection.text, 'зову /handoff');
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

    /// Task 488: the new field is made before the old one goes.
    testWidgets('goes with the field another took the place of', (
      tester,
    ) async {
      final said = session(
        project,
        summary: SessionSummary(overall: 'чиню панель', at: now),
      );
      Widget field(String key) => MaterialApp(
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: KeyedSubtree(
            key: ValueKey(key),
            child: SessionWordsField(
              session: said,
              links: links,
              selection: selection,
            ),
          ),
        ),
      );
      await tester.pumpWidget(field('one'));
      await tester.pump();
      final line = tester.getRect(
        find.byKey(const ValueKey('session-words-overall')),
      );
      await drag(
        tester,
        line.centerLeft + const Offset(1, 0),
        line.centerRight - const Offset(1, 0),
      );
      expect(selection.text, 'чиню панель');

      await tester.pumpWidget(field('two'));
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
        kind: HeldKind.task,
        type: TrackerTypeKey.feature,
        workflow: null,
        number: 80,
        title: title,
        label: '#80 $title',
        state: 'in progress',
        pill: (_) => const SizedBox.shrink(),
        lineState: (_) => const SizedBox.shrink(),
        calling: false,
        plainWork: true,
        block: null,
        open: () {},
        turnType: () {},
        routine: false,
        routineKind: RoutineKind.periodic,
        stages: null,
        progress: null,
        epic: null,
        within: null,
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

    // A step alone: nothing to show but the field saying so.
    await pump(
      tester,
      session(
        project,
        summary: SessionSummary(now: 'writing the field test', at: now),
      ),
    );
    expect(find.byKey(const ValueKey('session-words-blank')), findsOneWidget);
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
    for (final piece in ['Цвет:', 'Вес:']) {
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
    // «question: answer», a quiet «; » between two, as the helper glues
    // them: «стрелки «→» и тихого « / » между вопросами больше нет» (the
    // owner's task 209, 2026-12-08); the answers kept with the arrow
    // shown so too.
    expect(text, 'Цвет: Серый; Вес: Обычный');
    final words = consoleTheme(Brightness.dark).foreground;
    for (final piece in ['Цвет:', 'Вес:', 'Серый', 'Обычный']) {
      expect(colours[piece], words, reason: piece);
    }
    final paint = MdPaint.of(
      tester.element(find.byKey(const ValueKey('session-words-ask'))),
    );
    expect(colours[';'], paint.marker.color, reason: 'quiet');
    final bold = paint.bold.fontWeight;
    expect(weights['Цвет:'], bold);
    expect(weights['Вес:'], bold);
    expect(weights['Серый'], isNot(bold));
    expect(weights['Обычный'], isNot(bold));
    expect(weights[';'], isNot(bold));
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

  // It was all in code's one colour: the owner's task 28, 2026-12-15.
  testWidgets('code in the owner\'s message has its tones\' colours', (
    tester,
  ) async {
    await pump(
      tester,
      session(
        project,
        summary: SessionSummary(
          overall: 'fixing',
          ask: "why?\n```dart\nfinal x = f('a');\n```",
          at: now,
        ),
      ),
    );
    final ask = tester.widget<Text>(
      find.byKey(const ValueKey('session-words-ask')),
    );
    Color? colour(String words) {
      Color? found;
      ask.textSpan!.visitChildren((child) {
        if (child is! TextSpan || child.text?.contains(words) != true) {
          return true;
        }
        found = child.style?.color;
        return false;
      });
      return found;
    }

    final console = consoleTheme(Brightness.dark);
    expect(colour('final'), console.brightBlue);
    expect(colour("'a'"), console.red);
    expect(colour('x ='), console.foreground);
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

  // Task 226: a session names a file `put_file` laid in its task by its
  // name alone, as History's page reads it (task 86): from the folders of
  // the tasks it holds before its own, a path with folders from its own
  // first. In the field it was read from the session's folder alone, and
  // the task's `requirements.md` did not open.
  group("a task's file named alone in the field", () {
    late String task;
    late String other;
    late _Held held;

    setUp(() {
      task = '${root.resolveSymbolicLinksSync()}/tracker/226-task';
      other = '${root.resolveSymbolicLinksSync()}/tracker/86-other';
      for (final name in [
        '$task/requirements.md',
        '$task/REVIEWREADME',
        '$task/plan.md',
        '$task/review-1.md',
        '$task/docs/plan.md',
        '$other/review-1.md',
        '$project/docs/plan.md',
        '$project/notes.md',
        '$task/notes.md',
      ]) {
        File(name).createSync(recursive: true);
      }
      held = _Held(const [])
        ..folders = [(number: 226, folder: task), (number: 86, folder: other)];
    });

    /// The middle of [words] in the field's task, on the screen.
    Offset middleOf(WidgetTester tester, String words) {
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.byKey(const ValueKey('session-words-overall')),
          matching: find.byType(RichText),
        ),
      );
      final start = paragraph.text.toPlainText().indexOf(words);
      expect(start, isNot(-1), reason: words);
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: start + words.length),
      );
      return paragraph.localToGlobal(boxes.first.toRect().center);
    }

    Future<void> commandClick(WidgetTester tester, Offset at) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: at);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      await mouse.down(at);
      await mouse.up();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      await mouse.removePointer();
    }

    Future<void> said(WidgetTester tester, String overall) => pump(
      tester,
      session(
        project,
        summary: SessionSummary(overall: overall, at: now),
      ),
      held: held,
    );

    /// The archived tasks' snapshots still coming: [folders], the held
    /// folders once they come.
    Completer<void> coming() {
      final gate = Completer<void>();
      held
        ..folders = []
        ..pending = gate.future;
      return gate;
    }

    void came(Completer<void> gate, List<MdTaskFolder> folders) {
      held
        ..folders = folders
        ..pending = null;
      gate.complete();
    }

    // The review of task 226, round 1, finding 2: a link's address, as
    // History's page reads it (the second review of task 182), waits for
    // the snapshots still coming before it is read from the session's
    // folder.
    testWidgets("a link waits for the snapshots before the session's file", (
      tester,
    ) async {
      final folders = held.folders;
      final gate = coming();
      await said(tester, 'см. [план](notes.md)');
      await commandClick(tester, middleOf(tester, 'план'));
      final early = opened.toList();
      came(gate, folders);
      await tester.pumpAndSettle();

      expect(early, isEmpty, reason: 'the archive is coming');
      expect(opened, [Uri.file('$task/notes.md')]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets("a link opens the file of a snapshot that came", (
      tester,
    ) async {
      final folders = held.folders;
      final gate = coming();
      await said(tester, 'см. [план](plan.md)');
      await commandClick(tester, middleOf(tester, 'план'));
      came(gate, folders);
      await tester.pumpAndSettle();

      expect(opened, [Uri.file('$task/plan.md')]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    // The same review, finding 3: words in backticks with no extension are
    // a link only once a task's folder has them, as History's page waits
    // for them (`_codeComingAt`).
    testWidgets('a name with no extension waits for the snapshots', (
      tester,
    ) async {
      final folders = held.folders;
      final gate = coming();
      await said(tester, 'см. `REVIEWREADME`');
      await commandClick(tester, middleOf(tester, 'REVIEWREADME'));
      came(gate, folders);
      await tester.pumpAndSettle();

      expect(opened, [Uri.file('$task/REVIEWREADME')]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    // The review of task 226, round 2, finding 1: a link to a file's name
    // and its line is no scheme, and it was read from the session's folder.
    testWidgets("a link to a name and line opens the task's file there", (
      tester,
    ) async {
      File('$project/requirements.md').createSync();
      final tabs = <(String, int?)>[];
      links.tab = (path, {line, at}) {
        tabs.add((path, line));
        return true;
      };
      await said(tester, 'см. [план](requirements.md:12)');
      await commandClick(tester, middleOf(tester, 'план'));

      expect(tabs, [('$task/requirements.md', 12)]);
      expect(opened, isEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets("a name alone opens the held task's file", (tester) async {
      await said(
        tester,
        'записал requirements.md, `REVIEWREADME` и [план](plan.md)',
      );

      await commandClick(tester, middleOf(tester, 'requirements'));
      await commandClick(tester, middleOf(tester, 'REVIEWREADME'));
      await commandClick(tester, middleOf(tester, 'план'));

      expect(opened, [
        Uri.file('$task/requirements.md'),
        Uri.file('$task/REVIEWREADME'),
        Uri.file('$task/plan.md'),
      ]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets("the task's name before the session's, a path with folders "
        "the session's", (tester) async {
      await said(tester, 'см. notes.md и docs/plan.md');

      await commandClick(tester, middleOf(tester, 'notes'));
      await commandClick(tester, middleOf(tester, 'plan'));

      expect(opened, [
        Uri.file('$task/notes.md'),
        Uri.file('$project/docs/plan.md'),
      ]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('a name in no task and not in the folder opens nothing', (
      tester,
    ) async {
      await said(tester, 'нет `NOWHERE` и nowhere.md');

      await commandClick(tester, middleOf(tester, 'NOWHERE'));
      await commandClick(tester, middleOf(tester, 'nowhere'));

      expect(opened, isEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('a name two tasks have offers a menu of the tasks', (
      tester,
    ) async {
      await said(tester, 'ревью в review-1.md');

      await commandClick(tester, middleOf(tester, 'review-1'));
      expect(opened, isEmpty);
      expect(find.text('#226 review-1.md'), findsOneWidget);
      await tester.tap(find.text('#86 review-1.md'));
      await tester.pumpAndSettle();

      expect(opened, [Uri.file('$other/review-1.md')]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    // Task 310: the right button reads a name as the Command-click does,
    // and as History's page offers it (task 86, proposal 3): the task's
    // file, a task each when two have the name. It offered no file there.
    Future<void> rightClick(WidgetTester tester, Offset at) async {
      await tester.tapAt(
        at,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
    }

    Future<void> choose(WidgetTester tester, String item) async {
      await tester.tap(find.text(item));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
    }

    testWidgets("the right button offers the held task's file", (tester) async {
      File('$project/requirements.md').createSync();
      await said(tester, 'записал requirements.md и `REVIEWREADME` тут');

      await rightClick(tester, middleOf(tester, 'requirements'));
      // The press is the file menu's: the selection's own stood over it.
      expect(find.text('Select All'), findsNothing);
      await choose(tester, 'Open in Code Editor');
      await rightClick(tester, middleOf(tester, 'REVIEWREADME'));
      await choose(tester, 'Open in Code Editor');

      expect(opened, [
        Uri.file('$task/requirements.md'),
        Uri.file('$task/REVIEWREADME'),
      ]);

      // Off a name, the selection's menu, as before.
      await rightClick(tester, middleOf(tester, 'тут'));
      expect(find.text('Select All'), findsOneWidget);
      expect(find.text('Open in Code Editor'), findsNothing);

      // The review of task 310, round 1, finding 2: the file's menu over
      // the selection's open, and both stood.
      await rightClick(tester, middleOf(tester, 'requirements'));
      expect(find.text('Open in Code Editor'), findsOneWidget);
      expect(find.text('Select All'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    // The same review, finding 1: a name the project's search finds nothing
    // for, its press taken by the file's menu, left no menu at all.
    testWidgets("a name nothing is found for, the selection's menu", (
      tester,
    ) async {
      final asked = <String>[];
      links = ConsoleLinks(
        opener: _Opener(opened),
        home: root.path,
        hostNames: const {},
        note: (_) {},
        beep: () {},
        find: (root, tail) async {
          asked.add(tail);
          return const [];
        },
      );
      await said(tester, 'удалил stale.md тут');

      await rightClick(tester, middleOf(tester, 'stale'));

      expect(asked, ['stale.md']);
      expect(find.text('Select All'), findsOneWidget);
      expect(find.text('Open in Code Editor'), findsNothing);
      await choose(tester, 'Select All');
      expect(find.text('Select All'), findsNothing, reason: 'closed');

      // A press elsewhere, or Escape, closes it.
      await rightClick(tester, middleOf(tester, 'stale'));
      expect(find.text('Copy'), findsOneWidget, reason: 'all chosen');
      await tester.tapAt(Offset.zero, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(find.text('Copy'), findsNothing);
      await rightClick(tester, middleOf(tester, 'stale'));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Copy'), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('the right button on a name two tasks have offers a task '
        'each', (tester) async {
      await said(tester, 'ревью в review-1.md');

      await rightClick(tester, middleOf(tester, 'review-1'));
      final first = find.text('#226 review-1.md');
      final second = find.text('#86 review-1.md');
      expect(first, findsOneWidget);
      expect(second, findsOneWidget);
      expect(tester.getRect(first).top, lessThan(tester.getRect(second).top));
      expect(find.text('Open in Code Editor'), findsNothing);
      await tester.tap(second);
      await tester.pumpAndSettle();
      await choose(tester, 'Open in Code Editor');

      expect(opened, [Uri.file('$other/review-1.md')]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('the right button waits for the snapshots', (tester) async {
      final folders = held.folders;
      final gate = coming();
      await said(tester, 'см. `REVIEWREADME`');
      await tester.tapAt(
        middleOf(tester, 'REVIEWREADME'),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Open in Code Editor'), findsNothing);
      came(gate, folders);
      await tester.pumpAndSettle();
      await choose(tester, 'Open in Code Editor');

      expect(opened, [Uri.file('$task/REVIEWREADME')]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  });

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

  /// A command stays whole where the paragraph wraps a message cut short:
  /// «в пикере в шапке беседы команда /handoff некорректно перенеслась»
  /// (the owner's task 257), the `/` at a line's end and `handoff` on the
  /// next. The words before it grow a letter at a time, so that the `/`
  /// comes to every column of the line once.
  testWidgets('a command is never wrapped after its slash', (tester) async {
    final ask = find.byKey(const ValueKey('session-words-ask'));
    var seen = 0;
    for (var letters = 0; letters < 40; letters++) {
      await pump(
        tester,
        session(
          project,
          summary: SessionSummary(
            askBefore: 'первый\nвторой\nтретий',
            ask:
                '\u001CУборка →\u001D Удалить ${'к' * letters}; '
                '\u001CPush →\u001D Да, отправить; \u001C/handoff →\u001D Нет',
            at: now,
          ),
        ),
      );
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: ask, matching: find.byType(RichText)),
      );
      final text = paragraph.text.toPlainText();
      final command = RegExp('/\u2060?handoff').firstMatch(text);
      if (command == null) continue;
      seen++;
      double top(int unit) => paragraph
          .getBoxesForSelection(
            TextSelection(baseOffset: unit, extentOffset: unit + 1),
          )
          .first
          .top;
      expect(
        top(command.end - 1),
        top(command.start),
        reason: '$letters letters: $text',
      );
    }
    expect(seen, greaterThan(20), reason: 'the command is shown');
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

  /// The tracker's items a session holds, at the top of its Conversation,
  /// drawn as the panel draws them: «этапы — плашками, как состояние на
  /// панели; кнопка, сворачивающая и разворачивающая шапку» (the owner's
  /// task 237, 2026-12-09), three views for the two. Before, a line of the
  /// console's each, in the palette's sky (tasks 80 and 115).
  group('a task the session holds', () {
    late List<String> opened;
    late List<String> turned;
    setUp(() {
      opened = [];
      turned = [];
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
    }) => (
      kind: kind,
      type: kind == HeldKind.task ? type : null,
      workflow: null,
      number: number,
      title: title,
      label: '#$number $title',
      state: state.toLowerCase(),
      pill: (_) =>
          pill ?? TrackerPill(words: state, colour: pillColour, onPlate: true),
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
      turnType: kind == HeldKind.task ? () => turned.add('#$number') : null,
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
      epic: kind == HeldKind.epic ? (project: project, number: number) : null,
      within: within == null ? null : (project: project, number: within),
    );

    ClosedTask closed(int number, {bool done = true, int? epic}) => (
      project: project,
      number: number,
      done: done,
      title: 'the task $number',
      open: () => opened.add('✓#$number'),
      epic: epic == null ? null : (project: project, number: epic),
    );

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

    /// The epic 207 with six tasks at work in it, nine it closed, and a task
    /// of no epic, as the mock of the fifth round has them; with [long],
    /// its stage now and its tasks' named at length, as a workflow of the
    /// project's own may name them, and the epic waiting for the owner.
    _Held epicOfSix({bool long = false}) =>
        _Held([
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
          ])
          ..closed = [
            for (final number in [89, 196, 160, 118, 86, 225, 208, 182, 185])
              closed(number, epic: 207, done: number != 118),
          ];

    Future<void> show(
      WidgetTester tester,
      _Held tasks, {
      HeldView view = HeldView.full,
      ValueChanged<HeldView>? onView,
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
              summary ??
              SessionSummary(
                overall: 'the console field',
                ask: 'merge it',
                answers: [
                  for (var index = 0; index < 3; index++)
                    SessionAnswer(text: 'answer $index', at: now),
                ],
                at: now,
              ),
        ),
        held: tasks,
        heldView: view,
        onHeldView: onView,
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
                            on: switch (epics[task.within?.number]) {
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
        TextStyle? found;
        text.text.visitChildren((span) {
          if (span is TextSpan && span.text != null) {
            found = span.style;
            return false;
          }
          return true;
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

      testWidgets('four points round the header at the sides and over it, '
          'two between it and the lines', (tester) async {
        await show(tester, epicOfSix());
        final field = tester.getRect(key('session-words'));
        final header = tester.getRect(key('held-header'));
        final overall = tester.getRect(key('session-words-overall'));
        expect(header.left - field.left, 4);
        expect(field.right - header.right, 4);
        expect(header.top - field.top, 4);
        expect(overall.top - header.bottom, 2);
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
        for (final view in HeldView.values) {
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

    testWidgets('stands first, over the task, a plate each, its state on '
        'the right', (tester) async {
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
      // Over the session's own lines, the mock's two points over them.
      expect(
        tester.getTopLeft(key('session-words-overall')).dy,
        tester.getBottomLeft(key('held-header')).dy + 2,
      );
      // The second plate under the first, the state at the plate's right.
      expect(
        tester.getTopLeft(key('held-81-plate')).dy,
        tester.getBottomLeft(key('held-80-plate')).dy + HeldHeader.gap,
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

    // Task 237, new case 5: the button goes to the other view and back,
    // staying where it is, with an epic and with none.
    for (final withEpic in [true, false]) {
      testWidgets('two presses go round the views, the button standing '
          'still (${withEpic ? 'an epic' : 'no epic'})', (tester) async {
        var view = HeldView.full;
        final tasks = _Held([
          if (withEpic)
            held(207, 'the epic', kind: HeldKind.epic, stage: 'work'),
          held(80, 'the header', within: withEpic ? 207 : null),
        ]);
        addTearDown(tasks.dispose);
        Future<void> again() => pump(
          tester,
          session(
            project,
            summary: SessionSummary(overall: 'the console field', at: now),
          ),
          held: tasks,
          heldView: view,
          onHeldView: (next) => view = next,
        );
        await again();
        final button = key('held-view-button');
        final at = tester.getRect(button);
        final seen = <HeldView>[view];
        for (var press = 0; press < 2; press++) {
          await tester.tapAt(at.center, kind: PointerDeviceKind.mouse);
          await again();
          seen.add(view);
          expect(tester.getRect(button), at, reason: '$view');
        }
        expect(seen, [HeldView.full, HeldView.compact, HeldView.full]);
        if (withEpic) {
          expect(
            find.descendant(of: key('held-207-band'), matching: button),
            findsOneWidget,
          );
        }
      });
    }

    // Task 237, finding 2 of its review: each view drew an item's stages in
    // another place, and each turn of it built them anew, the task read
    // again for why a stage was skipped. The epic, a task of it and one of
    // no epic, round the views.
    testWidgets("a turn of the view keeps each item's stages where they "
        'were read', (tester) async {
      final built = <String>[];
      HeldTask counted(HeldTask task) => (
        kind: task.kind,
        type: task.type,
        workflow: task.workflow,
        number: task.number,
        title: task.title,
        label: task.label,
        state: task.state,
        pill: task.pill,
        lineState: task.lineState,
        calling: task.calling,
        plainWork: task.plainWork,
        block: task.block,
        open: task.open,
        turnType: task.turnType,
        routine: task.routine,
        routineKind: task.routineKind,
        stages: switch (task.stages) {
          final stages? => (
            cycle: stages.cycle,
            item: stages.item,
            read: (build) =>
                _Built('#${task.number}', built, child: stages.read(build)),
          ),
          null => null,
        },
        progress: task.progress,
        epic: task.epic,
        within: task.within,
      );
      final tasks = _Held([
        counted(held(207, 'the epic', kind: HeldKind.epic, stage: 'work')),
        counted(held(80, 'the header', within: 207)),
        counted(held(246, 'check the limits')),
      ]);
      addTearDown(tasks.dispose);
      for (final view in [HeldView.full, HeldView.compact, HeldView.full]) {
        await pump(
          tester,
          session(
            project,
            summary: SessionSummary(overall: 'the console field', at: now),
          ),
          held: tasks,
          heldView: view,
        );
        expect(built, ['#207', '#80', '#246'], reason: '$view');
      }
    });

    // Task 237, finding 3 of its review: speech named the button and could
    // not press it, its press cut off with what it said.
    testWidgets('speech presses the button by its tip, round the views', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      var view = HeldView.full;
      final tasks = _Held([held(80, 'the header')]);
      addTearDown(tasks.dispose);
      Future<void> again() => pump(
        tester,
        session(
          project,
          summary: SessionSummary(overall: 'the console field', at: now),
        ),
        held: tasks,
        heldView: view,
        onHeldView: (next) => view = next,
      );
      for (final (tip, next) in [
        ('Compact', HeldView.compact),
        ('In full', HeldView.full),
      ]) {
        await again();
        final button = find.semantics.byLabel(tip);
        expect(button, findsOne, reason: tip);
        expect(
          button.evaluate().single.getSemanticsData(),
          isSemantics(isButton: true, hasTapAction: true, label: tip),
        );
        tester.semantics.tap(button);
        expect(view, next, reason: tip);
      }
      handle.dispose();
    });

    testWidgets("the button's sign and tip name the view it goes to, in "
        'English and in Russian', (tester) async {
      for (final (locale, tips) in [
        (const Locale('en'), ['Compact', 'In full']),
        (const Locale('ru'), ['Компактно', 'Полностью']),
      ]) {
        for (final (index, view) in HeldView.values.indexed) {
          await show(
            tester,
            _Held([held(80, 'the header')]),
            view: view,
            locale: locale,
          );
          final button = key('held-view-button');
          final tooltip = tester.widget<Tooltip>(
            find.descendant(of: button, matching: find.byType(Tooltip)),
          );
          expect(tooltip.message, tips[index], reason: '$locale $view');
          expect(
            tester
                .widget<Icon>(
                  find.descendant(of: button, matching: find.byType(Icon)),
                )
                .icon,
            [Icons.format_list_bulleted, Icons.menu][index],
          );
        }
      }
      // The hand over it.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(key('held-view-button')));
      await tester.pump();
      expect(
        RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
        SystemMouseCursors.click,
      );
    });

    // «под указателем подсвечена» (the design of task 261): the ground the
    // window's small buttons wear under the pointer ([HoverGround]), on its
    // epic's band and with none.
    for (final withEpic in [true, false]) {
      testWidgets('the button of the views is lit under the pointer '
          '(${withEpic ? 'an epic' : 'no epic'})', (tester) async {
        await show(
          tester,
          _Held([
            if (withEpic)
              held(207, 'the epic', kind: HeldKind.epic, stage: 'work'),
            held(80, 'the header', within: withEpic ? 207 : null),
          ]),
          onView: (_) {},
        );
        final button = key('held-view-button');
        Color? ground() =>
            (tester
                        .widget<DecoratedBox>(
                          find.descendant(
                            of: button,
                            matching: find.byType(DecoratedBox),
                          ),
                        )
                        .decoration
                    as BoxDecoration)
                .color;
        expect(ground(), isNull);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(tester.getCenter(button));
        await tester.pump();
        expect(ground(), HoverGround.colour(Theme.of(tester.element(button))));
        await mouse.moveTo(Offset.zero);
        await tester.pump();
        expect(ground(), isNull);
      });
    }

    // Task 237, new case 8, requirement 10.
    testWidgets('no item at work, no button; one task of no epic has it, '
        'right of its first line', (tester) async {
      final none = _Held(const []);
      await show(tester, none);
      expect(key('held-header'), findsNothing);
      expect(key('held-view-button'), findsNothing);

      final closedOnly = _Held(const [])..closed = [closed(89)];
      await show(tester, closedOnly);
      expect(key('session-words-closed-$project#89'), findsOneWidget);
      expect(key('held-view-button'), findsNothing);

      await show(tester, _Held([held(80, 'the header')]));
      final button = tester.getRect(key('held-view-button'));
      final plate = tester.getRect(key('held-80-plate'));
      expect(button.top, plate.top);
      expect(button.left, greaterThan(plate.right));
      expect(button.width, todoMarkWidth);
    });

    // Task 237, new case 7, requirement 9.
    testWidgets("the view changes the items alone: the session's lines "
        'stand in each', (tester) async {
      Rect? lineAt;
      double? under;
      for (final view in HeldView.values) {
        await show(tester, epicOfSix(), view: view);
        for (final line in [
          'session-words-overall',
          'session-words-ask',
          'session-words-answer-mark',
        ]) {
          expect(key(line), findsOneWidget, reason: '$view $line');
        }
        final overall = tester.getRect(key('session-words-overall'));
        // Right under the items, as far from them in each view.
        final from = overall.top - tester.getBottomLeft(key('held-header')).dy;
        under ??= from;
        expect(from, under, reason: '$view');
        // The mock's two points.
        expect(from, 2, reason: '$view');
        // As wide, where it was across.
        lineAt ??= overall;
        expect(overall.left, lineAt.left, reason: '$view');
        expect(overall.width, lineAt.width, reason: '$view');
        expect(words(tester, 'session-words-overall'), 'the console field');
      }
    });

    // Task 237, new case 1 is held_header_font_test.dart's: the test
    // font's squares wrap the line view onto lines it never takes.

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

    // Task 237, new case 10.
    testWidgets("an epic's band has its pill only while it waits for the "
        'owner', (tester) async {
      for (final view in HeldView.values) {
        await show(
          tester,
          _Held([held(207, 'the epic', kind: HeldKind.epic, stage: 'work')]),
          view: view,
        );
        expect(key('held-207-state'), findsNothing, reason: '$view');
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

    // Task 237, new case 12, after task 182: an epic's closed tasks before
    // its tasks at work, in the order they closed; a task of no epic after
    // the sections; a task of an epic the session does not hold, with them.
    for (final view in HeldView.values) {
      testWidgets('the order in the ${view.name} view', (tester) async {
        await show(
          tester,
          _Held([
              held(207, 'the epic', kind: HeldKind.epic, stage: 'work'),
              held(80, 'in the epic', within: 207),
              held(90, 'of no epic'),
              held(81, 'of an epic not held', within: 99),
              held(82, 'in the epic too', within: 207),
            ])
            ..closed = [
              closed(182, epic: 207),
              closed(100),
              closed(118, done: false, epic: 207),
            ],
          view: view,
        );
        final section = tester.getRect(key('held-207-section'));
        Rect at(String of) => tester.getRect(key(of));
        Rect plate(int number) => at('held-$number-plate');
        Rect chip(int number) => at('session-words-closed-$project#$number');
        // Those of no epic held, over everything.
        expect(chip(100).bottom, lessThan(section.top));
        // The epic's own in its section, before its tasks, as they closed.
        for (final number in [182, 118]) {
          expect(section.contains(chip(number).center), isTrue);
        }
        bool before(Rect one, Rect other) =>
            one.top < other.top ||
            one.top == other.top && one.left < other.left;
        expect(before(chip(182), chip(118)), isTrue);
        expect(before(chip(118), plate(80)), isTrue);
        expect(before(plate(80), plate(82)), isTrue);
        for (final number in [80, 82]) {
          expect(section.contains(plate(number).center), isTrue);
        }
        // Of no epic, and of one not held, under the section, in order.
        for (final number in [90, 81]) {
          expect(plate(number).top, greaterThan(section.bottom));
        }
        expect(before(plate(90), plate(81)), isTrue);
      });
    }

    // Task 237, new case 14: the plates wear their blocks' colours, as the
    // tabs and the panel do (task 238), grey with none chosen; the tasks
    // closed the Archive's.
    testWidgets("the plates wear their blocks' colours", (tester) async {
      Future<void> look(Map<CompactBlockKind, DrawerColour>? colours) => show(
        tester,
        _Held([
          held(207, 'the epic', kind: HeldKind.epic, stage: 'work'),
          held(80, 'the header', within: 207),
          held(81, 'of no epic'),
        ])..closed = [closed(89, epic: 207)],
        colours: colours,
      );
      Color? edge(String of) =>
          ((tester.widget<Container>(key(of)).decoration! as BoxDecoration)
                      .border!
                  as Border)
              .top
              .color;

      await look({
        CompactBlockKind.trackerWorking: const DrawerColour.hue(
          SectionHue.violet,
        ),
        CompactBlockKind.trackerArchive: const DrawerColour.hue(
          SectionHue.teal,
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
      final teal = const SectionPaint(
        hue: SectionHue.teal,
        step: 0,
        byOwner: true,
      ).colour(brightness);
      expect(edge('session-words-closed-$project#89'), tintedOutline(teal));

      await look(null);
      final grey = defaultSectionPaint.colour(brightness);
      final greyInside = defaultSectionPaint.nested.colour(brightness);
      expect(
        fill(tester, 'held-80-plate'),
        tintedGround(theme, greyInside, depth: 1),
      );
      expect(frame(tester, 'held-80-plate'), tintedOutline(greyInside));
      expect(fill(tester, 'held-207-band'), headingBand(theme, grey));
      expect(edge('session-words-closed-$project#89'), tintedOutline(grey));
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
      ])..closed = [closed(89, epic: 207), closed(100)];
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

        // The number of a task closed in the quiet words of a row on the
        // ground it stands on: the epic's, by the tracker's fraction since
        // task 265 ([trackerQuiet]), or none.
        for (final view in HeldView.values) {
          testWidgets('the tasks closed in the ${view.name} view, '
              '${brightness.name}', (tester) async {
            await show(
              tester,
              epicAndOne(),
              view: view,
              brightness: brightness,
              colours: colours,
            );
            final theme = Theme.of(tester.element(key('held-header')));
            final teal = hue(SectionHue.teal, brightness);
            Color? numberOf(int n) {
              final text = tester.widget<Text>(
                key('session-words-closed-$project#$n-words'),
              );
              return (text.textSpan! as TextSpan).children![1].style?.color;
            }

            expect(numberOf(89), trackerQuiet(theme, teal));
            expect(
              numberOf(100),
              quietIn(theme, theme.textTheme.bodySmall, null)!.color,
            );
          });
        }
      }

      // Finding 1 of the first review of task 260: a task in an epic of the
      // same block's colour is a section inside the epic's with no colour of
      // its own, and wears the epic's a step on, as the Agents block paints
      // one ([SectionPaint.nested], [paintSections]): its ground, its line,
      // its title, its number and its stages are worked out from it. One of
      // a block of its own colour keeps it, as above.
      for (final brightness in Brightness.values) {
        for (final view in HeldView.values) {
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
        for (final view in HeldView.values) {
          await show(tester, epicAndOne(), view: view, colours: colours);
          Rect plate(int n) => tester.getRect(key('held-$n-plate'));
          final inside = plate(80);
          final solid = plate(81);
          // A section's four points either side narrow the plate in it.
          expect(inside.height, solid.height, reason: '$view');
          expect(
            inside.width,
            solid.width - 2 * HeldHeader.gap,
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

    // «по умолчанию режим "Компактно"» (the owner, 2026-12-26, task 539).
    testWidgets('a session no view was chosen for has the compact one', (
      tester,
    ) async {
      final tasks = _Held([held(80, 'the header')]);
      addTearDown(tasks.dispose);
      await withClock(Clock.fixed(now), () async {
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: localizationDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Material(
              child: SessionSectionsScope(
                notifier: SessionSections(),
                child: SessionWordsField(
                  session: session(project),
                  links: links,
                  held: tasks,
                ),
              ),
            ),
          ),
        );
      });
      expect(key('held-80-cells'), findsOneWidget);
      expect(key('held-80-stages'), findsNothing);
      expect(
        tester.widget<HeldHeader>(key('held-header')).view,
        HeldView.compact,
      );
    });

    testWidgets("a held task shows its kind's sign and a press turns its "
        'kind', (tester) async {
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
      expect(turned, ['#80']);
      expect(opened, isEmpty, reason: 'the sign is no link to the tab');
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
      // The button on the first section's band alone.
      expect(
        find.descendant(
          of: key('held-12-band'),
          matching: key('held-view-button'),
        ),
        findsOneWidget,
      );
      expect(key('held-view-button'), findsOneWidget);
    });

    testWidgets('a waiting task has no exclamation mark', (tester) async {
      await show(
        tester,
        _Held([held(80, 'the header', state: 'WAITS FOR YOU', calling: true)]),
      );
      expect(find.text('!'), findsNothing);
      expect(find.textContaining('!'), findsNothing);
    });

    // Its stage now in the calling colour, in every view.
    testWidgets('a task waiting for the owner calls by its stage now', (
      tester,
    ) async {
      for (final view in HeldView.values) {
        await show(
          tester,
          _Held([
            held(80, 'the header', state: 'WAITS FOR YOU', calling: true),
          ]),
          view: view,
        );
        final brightness = Theme.of(tester.element(key('held-header')))
            .brightness;
        final of = switch (view) {
          HeldView.full => 'held-80-stage-build',
          HeldView.compact => 'held-80-cell-build',
        };
        expect(fill(tester, of), markCalling(brightness), reason: '$view');
      }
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
        lessThanOrEqualTo((plate.width - 8) * HeldHeader.stateShare),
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
      expect(turned, isEmpty, reason: 'the title turns no kind');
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
      final views = <HeldView>[];
      for (final view in HeldView.values) {
        await show(
          tester,
          epicOfSix(long: true),
          view: view,
          onView: views.add,
        );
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

        // Between its tasks nothing is pressed; the sign and the button of
        // the views have presses of their own.
        opened.clear();
        final first = tester.getRect(key('held-237-plate'));
        final next = tester.getRect(key('held-238-plate'));
        await press(Offset(first.center.dx, (first.bottom + next.top) / 2));
        expect(turned, isEmpty);
        await press(tester.getCenter(key('held-237-sign')));
        expect(turned, ['#237'], reason: view.name);
        turned.clear();
        await press(tester.getCenter(key('held-view-button')));
        expect(views, [view.next]);
        views.clear();
        expect(opened, isEmpty, reason: view.name);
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

    testWidgets('it fills a field with nothing said, with no hint, and goes '
        'as the session lets it go', (tester) async {
      final tasks = _Held([held(80, 'the header')]);
      addTearDown(tasks.dispose);
      await pump(tester, session(project), held: tasks);
      expect(words(tester, 'held-80'), 'the header');
      expect(key('session-words-blank'), findsNothing);

      tasks.tasks = [held(80, 'the header, renamed')];
      await tester.pump();
      expect(words(tester, 'held-80'), 'the header, renamed');

      tasks.tasks = [];
      await tester.pump();
      expect(key('session-words-blank'), findsOneWidget);
    });

    // Task 237, new cases 18–20: the tracker read anew.
    testWidgets('a stage passed moves the fill on, the plates staying; a '
        'task closed leaves for a chip; a task taken stands in its '
        'section', (tester) async {
      for (final view in [HeldView.full, HeldView.compact]) {
        final tasks = _Held([
          held(207, 'the epic', kind: HeldKind.epic, stage: 'work'),
          held(80, 'the header', within: 207),
          held(81, 'the next', within: 207),
        ])..closed = [closed(89, epic: 207)];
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

        // #80 closed: its plate gone, its chip last of the epic's closed.
        tasks
          ..tasks = [
            held(207, 'the epic', kind: HeldKind.epic, stage: 'work'),
            held(81, 'the next', within: 207),
          ]
          ..closed = [closed(89, epic: 207), closed(80, epic: 207)];
        await tester.pump();
        expect(key('held-80-plate'), findsNothing);
        final chips = [
          tester.getRect(key('session-words-closed-$project#89')),
          tester.getRect(key('session-words-closed-$project#80')),
        ];
        expect(chips[1].left, greaterThan(chips[0].right));
        expect(
          chips[1].bottom,
          lessThan(tester.getRect(key('held-81-plate')).top),
        );

        // #83 taken: its plate in the section, after #81.
        tasks.tasks = [
          held(207, 'the epic', kind: HeldKind.epic, stage: 'work'),
          held(81, 'the next', within: 207),
          held(83, 'the new one', within: 207),
        ];
        await tester.pump();
        final section = tester.getRect(key('held-207-section'));
        final added = tester.getRect(key('held-83-plate'));
        expect(section.contains(added.center), isTrue);
        expect(
          added.top,
          greaterThan(tester.getRect(key('held-81-plate')).bottom),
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
        held: tasks,
        heldView: view,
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
            for (final view in HeldView.values) {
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
  /// Chips since task 237, in a contour of the Archive's colour.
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

    /// A plate held: a task's, or an epic's section ([epic]).
    HeldTask held(int number, {bool epic = false}) => (
      kind: epic ? HeldKind.epic : HeldKind.task,
      type: epic ? null : TrackerTypeKey.feature,
      workflow: null,
      number: number,
      title: 'the ${epic ? 'epic' : 'task'} $number',
      label: '#$number the ${epic ? 'epic' : 'task'} $number',
      state: 'in progress',
      pill: (_) => const SizedBox(width: 10, height: 10),
      lineState: (_) => const SizedBox(width: 10, height: 10),
      calling: false,
      plainWork: true,
      block: null,
      open: () {},
      turnType: null,
      routine: false,
      routineKind: RoutineKind.periodic,
      stages: null,
      progress: null,
      epic: epic ? (project: project, number: number) : null,
      within: null,
    );

    Finder task(int number, {String? of}) =>
        find.byKey(ValueKey('session-words-closed-${of ?? project}#$number'));

    Finder plate(int number) => find.byKey(ValueKey('held-$number-plate'));

    String said(WidgetTester tester, int number, {String? of}) => tester
        .widget<Text>(
          find.byKey(
            ValueKey('session-words-closed-${of ?? project}#$number-words'),
          ),
        )
        .textSpan!
        .toPlainText();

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
    /// 182, 2026-12-08); the tick green and the cross red of the palette,
    /// as the stages' (task 237).
    testWidgets('each the sign of how it ended before its number, in the '
        'order they closed', (tester) async {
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
      // On one line, in the order given.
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

      expect(
        tester.getBottomLeft(task(89)).dy + HeldHeader.gap,
        tester.getTopLeft(plate(80)).dy,
      );
      // The one of an epic the field does not name with them.
      expect(tester.getTopLeft(task(90)).dy, tester.getTopLeft(task(89)).dy);
      expect(
        tester.getTopLeft(plate(81)).dy,
        greaterThan(tester.getTopLeft(plate(80)).dy),
      );
      expect(tester.getTopLeft(task(89)).dx, tester.getTopLeft(plate(80)).dx);
    });

    /// «(если они в эпике). если есть эпик, но задачи не в эпике, то они
    /// становятся НАД эпиком» (the owner's task 182, 2026-12-08).
    testWidgets('with an epic named, its own in its section, before its '
        'tasks at work; the others over the epic', (tester) async {
      await show(
        tester,
        _Held([
            held(207, epic: true),
            (
              kind: HeldKind.task,
              type: TrackerTypeKey.feature,
              workflow: null,
              number: 208,
              title: 'the task 208',
              label: '#208 the task 208',
              state: 'in progress',
              pill: (_) => const SizedBox(width: 10, height: 10),
              lineState: (_) => const SizedBox(width: 10, height: 10),
              calling: false,
              plainWork: true,
              block: null,
              open: () {},
              turnType: null,
              routine: false,
              routineKind: RoutineKind.periodic,
              stages: null,
              progress: null,
              epic: null,
              within: (project: project, number: 207),
            ),
          ])
          ..closed = [
            closed(182, epic: 207),
            closed(100),
            closed(118, done: false, epic: 207),
            closed(150, epic: 99),
          ],
      );

      final section = find.byKey(const ValueKey('held-207-section'));
      // The others, over the epic, in the order they closed.
      for (final number in [100, 150]) {
        expect(
          tester.getBottomLeft(task(number)).dy + HeldHeader.gap,
          tester.getTopLeft(section).dy,
          reason: '#$number',
        );
      }
      expect(
        tester.getTopLeft(task(150)).dx,
        greaterThan(tester.getTopRight(task(100)).dx),
      );
      // The epic's own, in its section, over its tasks.
      for (final number in [182, 118]) {
        expect(
          find.descendant(of: section, matching: task(number)),
          findsOneWidget,
          reason: '#$number',
        );
        expect(
          tester.getBottomLeft(task(number)).dy,
          lessThan(tester.getTopLeft(plate(208)).dy),
          reason: '#$number',
        );
      }
      expect(
        tester.getTopLeft(task(118)).dx,
        greaterThan(tester.getTopRight(task(182)).dx),
      );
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
      expect(tester.getTopRight(task(159)).dx, lessThanOrEqualTo(800));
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
      await pump(tester, session(project), held: held);
      expect(find.byKey(const ValueKey('session-words-closed')), findsNothing);
      expect(find.byKey(const ValueKey('session-words-blank')), findsOneWidget);

      held.closed = [closed(89)];
      await tester.pump();
      expect(task(89), findsOneWidget);
      expect(find.byKey(const ValueKey('session-words-blank')), findsNothing);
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
