import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/action_log.dart' show ActOf;
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_palette.dart';
import 'package:saqlume/console/drawer_colour.dart';
import 'package:saqlume/console/drawer_line.dart';
import 'package:saqlume/console/drawer_menu.dart';
import 'package:saqlume/console/held_view_tabs.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/model/held_view.dart';
import 'package:saqlume/core/model/window_values.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/markdown/md_doc.dart';
import 'package:saqlume/panel/block_arrangement.dart' show CompactBlockKind;
import 'package:saqlume/panel/block_colour.dart' show BlockColoursScope;
import 'package:saqlume/panel/blocks/agent_marks.dart' show AgentMark;
import 'package:saqlume/panel/blocks/section_colours.dart'
    show SectionHue, SectionPaint, defaultSectionPaint;
import 'package:saqlume/panel/compact_block.dart';
import 'package:saqlume/panel/palette_strip.dart';
import 'package:saqlume/shared/window_measure.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_card.dart' show TrackerTaskCard;
import 'package:saqlume/tracker/tracker_model.dart' show trackerChangesTabPath;
import 'package:saqlume/tracker/tracker_task_view.dart'
    show trackerTabLabel, trackerTabNumber, trackerTabShortLabel, trackerTabTip;
import 'package:saqlume/window/file_tabs_bar.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/fake_helper.dart';
import '../support/hand_ticker.dart';
import '../support/snapshot_fixtures.dart';
import '../support/tracker_workflow_fixture.dart';

/// The owner's word of 2026-11-11: «при большом кол-ве открытых вкладок
/// новую вкладку не видно. а самая правая вкладка сливается с "Текст" -
/// нужен какой-то разделитель. и думаю, что "Консоль" нужна всегда
/// на экране».
void main() {
  final files = [
    for (var i = 0; i < 20; i++) '/Users/owner/work/docs/file-$i.md',
  ];
  final bar = find.byType(FileTabsBar);

  /// What the bar told: a file carried to its place, a tab pressed.
  final moved = <(String, int)>[];
  final pressed = <String?>[];
  final closed = <String>[];
  final looks = <MdLook>[];
  final browsed = <String>[];
  var pagesClosed = 0;

  Future<void> show(
    WidgetTester tester,
    FileTabs tabs, {
    double width = 500,
    String? home,
    bool conversation = false,
    bool conversationShown = false,
    DrawerMenuBuilder? conversationMenu,
    TrackerBook? tracker,
    Set<String> fleeting = const {},
    String? page,
    List<FileTabsPage> pages = const [],
    String? item,
    bool pageCloses = false,
    Map<DrawerKind, DrawerColour>? chosen,
    Map<CompactBlockKind, DrawerColour>? blocks,
    double textScale = 1,
    Listenable? reveals,
    bool? changes,
    HeldView? view,
    int fontSize = 13,
    Locale locale = const Locale('en'),
  }) async {
    moved.clear();
    looks.clear();
    pressed.clear();
    closed.clear();
    pagesClosed = 0;
    tester.view
      ..physicalSize = Size(width, 200)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery.withClampedTextScaling(
          minScaleFactor: textScale,
          maxScaleFactor: textScale,
          child: child!,
        ),
        home: Material(
          child: Align(
            alignment: Alignment.topLeft,
            child: _Chosen(
              start: chosen,
              blocks: blocks,
              child: WindowMeasured(
                values: WindowValues.fromJson({'window.font_size': fontSize})!,
                child: FileTabsBar(
                  pageAction: view == null
                      ? null
                      : HeldViewTabs(view: view, onView: (_) {}),
                  tabs: tabs,
                  page: page,
                  pages: pages,
                  item: item,
                  tracker: tracker,
                  fleeting: fleeting,
                  onShow: pressed.add,
                  onMove: (path, to) => moved.add((path, to)),
                  onClose: closed.add,
                  // As the centre gives it: an item's page or a project's.
                  onClosePage: item != null || pageCloses
                      ? () => pagesClosed++
                      : null,
                  onEdit: (_) {},
                  onReveal: (_) {},
                  onBrowse: browsed.add,
                  home: home,
                  onLook: looks.add,
                  changes: changes,
                  conversation: conversation,
                  conversationShown: conversationShown,
                  onConversation: () => pressed.add(_conversation),
                  conversationMenu: conversationMenu,
                  reveals: reveals,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  // Task 619, and the review of its design: the views took the room of the
  // tabs of the tasks over a Conversation, and of the names of a project's.
  group('with the views of the tasks', () {
    final strip = find.byKey(const ValueKey('file-tabs-strip'));
    final views = find.byType(HeldViewTabs);

    for (final (locale, project, working, analytics) in [
      (const Locale('en'), 'Project', 'In progress · 2 waiting', 'Analytics'),
      (const Locale('ru'), 'Проект', 'В работе · ждут 2', 'Аналитика'),
    ]) {
      for (final fontSize in [13, 18]) {
        for (final conversation in [true, false]) {
          testWidgets('${conversation ? 'a Conversation' : '«In progress»'} '
              'keeps its tabs in a narrow bar, $locale at $fontSize', (
            tester,
          ) async {
            for (final width in [320.0, 480.0, 900.0]) {
              await show(
                tester,
                FileTabs(files: files),
                width: width,
                view: HeldView.compact,
                fontSize: fontSize,
                locale: locale,
                conversation: conversation,
                conversationShown: conversation,
                page: conversation ? null : project,
                pages: conversation
                    ? const []
                    : [
                        for (final label in [working, analytics])
                          (
                            key: ValueKey(label),
                            label: label,
                            shown: label == working,
                            what: ActOf.page,
                            onShow: () {},
                          ),
                      ],
              );
              final reason = '$width';
              expect(tester.takeException(), isNull, reason: reason);
              expect(tester.getRect(views).right, width, reason: reason);
              final words = AppLocalizations.of(tester.element(bar))!;
              for (final label
                  in conversation
                      ? [words.fileTabConsole, words.viewHistory]
                      : [project, working, analytics]) {
                expect(
                  tester.getSize(find.text(label)).width,
                  greaterThanOrEqualTo(FileTabsBar.leastWords),
                  reason: '$label at $reason',
                );
              }
              expect(
                tester.getSize(strip).width,
                width < 480
                    ? greaterThan(FileTabsBar.leastWords)
                    : greaterThanOrEqualTo(FileTabsBar.least),
                reason: reason,
              );
            }
          });
        }
      }
    }

    testWidgets('they give up their room before a name is cut, and go under '
        'a file', (tester) async {
      Future<(double, bool)> at(double width) async {
        await show(
          tester,
          FileTabs(files: files),
          width: width,
          view: HeldView.full,
          conversation: true,
          conversationShown: true,
        );
        return (
          tester.getSize(views).width,
          find.byTooltip('Conversation').evaluate().isNotEmpty,
        );
      }

      final (wide, _) = await at(900);
      final seen = <(double, bool)>[];
      for (var width = 900.0; width >= 200; width -= 5) {
        final now = await at(width);
        expect(tester.takeException(), isNull, reason: '$width');
        if (seen.isEmpty || seen.last != now) seen.add(now);
      }
      expect(seen, [(wide, false), (wide - 30, false), (wide - 30, true)]);
      await show(
        tester,
        FileTabs(files: files, shown: files.first),
        view: HeldView.full,
      );
      expect(views, findsNothing);
    });
  });

  /// The colour of the line under the tabs.
  Color lineOf(WidgetTester tester) => tester
      .widget<ColoredBox>(
        find.descendant(
          of: find.byKey(const ValueKey('file-tabs-line')),
          matching: find.byType(ColoredBox),
        ),
      )
      .color;

  /// A press of the right button on [finder], a mouse's.
  Future<void> rightClick(WidgetTester tester, Finder finder) async {
    final mouse = await tester.startGesture(
      tester.getCenter(finder),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pump(const Duration(milliseconds: 80));
    await mouse.up();
    await tester.pumpAndSettle();
  }

  /// The ground of the tab whose words are [text]: none on the bar's own.
  Color? fillOf(WidgetTester tester, String text) => tester
      .widget<Container>(
        find
            .ancestor(of: find.text(text), matching: find.byType(Container))
            .first,
      )
      .color;

  /// The words of the tab whose words are [text].
  Color wordsOf(WidgetTester tester, String text) =>
      tester.widget<Text>(find.text(text)).style!.color!;

  /// The words of a tab in [paint] not shown, which wears no fill: its
  /// words' colour muted on the bar's ground. «плохо видно какой сейчас таб
  /// активен», «делай 1» (the owner's task 115, 2026-12-05).
  Color muted(WidgetTester tester, SectionPaint paint) {
    final theme = Theme.of(tester.element(bar));
    final colours = drawerLineColours(theme.brightness, paint);
    final under = theme.colorScheme.surfaceContainer.withValues(alpha: 1);
    return Color.lerp(
      under,
      Color.alphaBlend(colours.words, under),
      DrawerChoice.paleWords,
    )!;
  }

  /// The ground of a tab in [paint] shown: solid on the console's ground.
  Color solid(WidgetTester tester, SectionPaint paint) {
    final brightness = Theme.of(tester.element(bar)).brightness;
    return Color.alphaBlend(
      drawerLineColours(brightness, paint).fill,
      consoleTheme(brightness).background,
    );
  }

  /// A tracker of [_project] listing [items] in [_workflow], its archive
  /// holding [archive], read, or with its list [unread] yet.
  Future<TrackerBook> trackerOf(
    WidgetTester tester,
    List<Map<String, Object?>> items, {
    List<Map<String, Object?>> archive = const [],
    Map<String, Object?> workflow = _workflow,
    bool unread = false,
  }) async {
    final helper = FakeHelper()
      ..reply('tracker_archive', {
        'version': 'v1',
        'rows': archive,
        'next': null,
      })
      ..reply('tracker_list', {
        'project': _project,
        'exists': true,
        'revision': 1,
        'workflow': workflow,
        'items': items,
        'aliases': <String, Object?>{},
        'notes': null,
        if (archive.isNotEmpty) 'archive': {'version': 'v1'},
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
    final book = TrackerBook(controller);
    addTearDown(book.dispose);
    await tester.runAsync(() async {
      await controller.start();
      await pumpEventQueue();
      if (unread) return;
      await book.watch(_project);
      await pumpEventQueue();
    });
    if (unread) return book;
    expect(book.list(_project)?.items, hasLength(items.length));
    return book;
  }

  /// The pointer on [finder], a mouse's, and the frame after.
  Future<TestGesture> hover(WidgetTester tester, Finder finder) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: const Offset(1, 190));
    await mouse.moveTo(tester.getCenter(finder));
    await tester.pump();
    return mouse;
  }

  testWidgets("a tracker task's tab is named by its number, with no look", (
    tester,
  ) async {
    const task = 'tracker:/Users/owner/work#13';
    await show(tester, FileTabs(files: [files[0], task], shown: task));
    expect(find.text('#13'), findsOneWidget);
    expect(find.text('Text'), findsNothing);
    expect(find.text('Source'), findsNothing);
  });

  testWidgets("a new task's tab is named, with no look and no path", (
    tester,
  ) async {
    const task = 'tracker-new:/Users/owner/work#d1@8';
    const epic = 'tracker-new:/Users/owner/work#d2@epic';
    await show(
      tester,
      FileTabs(files: [files[0], task, epic], shown: task),
      width: 1200,
      home: '/Users/owner',
    );
    expect(find.text('New task in #8'), findsOneWidget);
    expect(find.text('New epic'), findsOneWidget);
    // Over each its name, as over a task's: no file to give the path of.
    expect(find.byTooltip('New task in #8'), findsOneWidget);
    expect(find.text('Text'), findsNothing);
    expect(find.text('Source'), findsNothing);
  });

  // A file's name stands whole while there is room; a tracker item's tab
  // is its number alone and never cut (task 238, requirement 7: «Номер
  // стоит всегда... Ни названия, ни этапа»).
  testWidgets("a file's name stands whole, an item's tab is its number", (
    tester,
  ) async {
    final long = '/Users/owner/work/docs/${'a-very-long-name-' * 4}.md';
    const task = 'tracker:/Users/owner/work#13';
    await show(tester, FileTabs(files: [long, task], shown: long), width: 1600);
    expect(
      tester.getSize(find.text(long.split('/').last)).width,
      greaterThan(240),
    );
    expect(find.byTooltip(long), findsOneWidget);
    final label = find.text('#13');
    expect(
      tester.renderObject<RenderParagraph>(label).didExceedMaxLines,
      isFalse,
    );
  });

  // The owner on 2026-11-22: «в тултипе на вкладке каталог пользователя
  // заменяй на ~».
  testWidgets("a tab's tooltip writes the home folder ~", (tester) async {
    await show(
      tester,
      FileTabs(files: [files[0]], shown: files[0]),
      home: '/Users/owner',
    );
    expect(find.byTooltip('~/work/docs/file-0.md'), findsOneWidget);
  });

  // The review of task 532, finding 1: the page's three tabs and the look's
  // three left a file of a project's page no room at all.
  for (final count in [1, 3]) {
    testWidgets("a project's own tabs give way in the narrowest centre: the "
        'file shown keeps its tab, its looks stand whole ($count)', (
      tester,
    ) async {
      await show(
        tester,
        FileTabs(files: files.take(count).toList(), shown: files.first),
        width: 480.0,
        // The test's letters are squares; about as wide as the panel's.
        textScale: 0.6,
        page: 'Project',
        pages: [
          for (final label in ['In progress · 3 waiting', 'Analytics'])
            (
              key: ValueKey('page-$label'),
              label: label,
              shown: false,
              what: ActOf.page,
              onShow: () {},
            ),
        ],
        changes: false,
      );

      expect(tester.takeException(), isNull);
      final file = tester.getRect(find.byKey(ValueKey(files.first)));
      final look = tester.getRect(find.byKey(const ValueKey('file-look-text')));
      final last = tester.getRect(
        find.byKey(const ValueKey('file-look-changes')),
      );
      final own = tester.getRect(find.byKey(const ValueKey('page-Analytics')));
      expect(file.width, greaterThanOrEqualTo(FileTabsBar.least - 1));
      expect(file.left, greaterThanOrEqualTo(own.right));
      expect(file.right, lessThanOrEqualTo(look.left));
      expect(last.right, lessThanOrEqualTo(480.0));
      expect(find.byTooltip('In progress · 3 waiting'), findsOneWidget);
    });
  }

  // The review of task 619, finding 2: the names of the tabs pinned kept
  // their least, and the file shown had none left for its own.
  for (final fontSize in [13, 18]) {
    for (final conversation in [true, false]) {
      testWidgets('the file shown with its looks is named before the '
          '${conversation ? "session's" : "project's"} own tabs, in Russian '
          'at $fontSize', (tester) async {
        await show(
          tester,
          FileTabs(files: files, shown: files.first),
          width: 480,
          // The test's letters are squares; about as wide as the window's.
          textScale: 0.5,
          fontSize: fontSize,
          locale: const Locale('ru'),
          view: HeldView.compact,
          conversation: conversation,
          page: conversation ? null : 'Проект',
          pages: conversation
              ? const []
              : [
                  for (final label in ['В работе · ждут 2', 'Аналитика'])
                    (
                      key: ValueKey(label),
                      label: label,
                      shown: false,
                      what: ActOf.page,
                      onShow: () {},
                    ),
                ],
          changes: false,
        );
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('file-look-changes')), findsOneWidget);
        expect(
          tester.getSize(find.byKey(const ValueKey('file-tabs-strip'))).width,
          greaterThanOrEqualTo(FileTabsBar.least),
        );
      });
    }
  }

  // «Мимолётная вкладка остаётся курсивом» (the design of task 74), past the
  // edge too.
  testWidgets('a fleeting tab is slanted, another is not', (tester) async {
    await show(
      tester,
      FileTabs(files: files, shown: files[5]),
      fleeting: {files[5]},
    );
    FontStyle? styleOf(String name) => tester
        .widget<Text>(find.text(name, skipOffstage: false))
        .style
        ?.fontStyle;
    expect(styleOf('file-5.md'), FontStyle.italic);
    expect(styleOf('file-6.md'), isNot(FontStyle.italic));
  });

  // «беседу сделать отдельной вкладкой наравне с Консолью. всегда есть,
  // не закрывается» (the owner's task 74, 2026-12-03); «верни цвет табу
  // Беседы» (2026-12-04); «у вкладок Консоли, Беседы и остальных убрать
  // верхнюю разделительную полосу», «таб Консоли - индиго» (task 115,
  // 2026-12-05), and that day's afternoon, «разделительную полосу цвета
  // вкладки верни». The console's tab was sky from task 74 till then.
  testWidgets("History's tab stands right of the console's, with no close "
      'and no buttons; each wears its colours, solid shown and in its '
      'muted words otherwise, the console\'s indigo, and a line in the shown tab\'s '
      'colour runs under the tabs', (tester) async {
    final orange = drawerLineColours(Brightness.light, historyPaint);
    final indigo = drawerLineColours(Brightness.light, consolePaint);
    final ground = consoleTheme(Brightness.light).background;
    final history = find.byKey(const ValueKey('file-tab-history'));
    final console = find.byKey(const ValueKey('file-tab-console'));
    Color? fill(Finder tab) => tester
        .widget<Container>(
          find.descendant(of: tab, matching: find.byType(Container)).first,
        )
        .color;
    Color words(String text) =>
        tester.widget<Text>(find.text(text)).style!.color!;

    expect(consolePaint.hue, SectionHue.indigo);
    await show(
      tester,
      const FileTabs(files: []),
      conversation: true,
      conversationShown: true,
    );
    final scheme = Theme.of(tester.element(history)).colorScheme;
    // A tab not shown wears no fill, its words muted on the bar's ground:
    // «плохо видно какой сейчас таб активен. особенно, когда активна
    // Консоль», «делай 1» (the owner's task 115, 2026-12-05).
    Color muted(DrawerLineColours colours) {
      final under = scheme.surfaceContainer.withValues(alpha: 1);
      return Color.lerp(
        under,
        Color.alphaBlend(colours.words, under),
        DrawerChoice.paleWords,
      )!;
    }

    expect(console, findsOneWidget);
    expect(history, findsOneWidget);
    expect(
      tester.getRect(history).left,
      greaterThanOrEqualTo(tester.getRect(console).right),
    );
    final solid = Color.alphaBlend(orange.fill, ground);
    expect(fill(history), solid);
    expect(words('Conversation'), Color.alphaBlend(orange.words, solid));
    expect(
      find.descendant(of: history, matching: find.byType(BlockAction)),
      findsNothing,
    );
    // A line under the tabs, History's orange while its tab is shown.
    final line = find.byKey(const ValueKey('file-tabs-line'));
    expect(
      tester.getRect(bar).height,
      FileTabsBar.height + DrawerLine.thickness,
    );
    expect(tester.getRect(history).bottom, tester.getRect(line).top);
    expect(tester.getRect(line).width, tester.getRect(bar).width);
    Color lineColour() => tester
        .widget<ColoredBox>(
          find.descendant(of: line, matching: find.byType(ColoredBox)),
        )
        .color;
    expect(lineColour(), orange.line);
    // The console's tab not shown: no fill, its words muted.
    expect(fill(console), isNull);
    expect(words('Console'), muted(indigo));

    // The console shown: its tab solid indigo, History's muted, its indigo
    // under the tabs.
    await show(tester, const FileTabs(files: []), conversation: true);
    final indigoSolid = Color.alphaBlend(indigo.fill, ground);
    expect(fill(console), indigoSolid);
    expect(words('Console'), Color.alphaBlend(indigo.words, indigoSolid));
    expect(fill(history), isNull);
    expect(words('Conversation'), muted(orange));
    expect(lineColour(), indigo.line);
    final high = FileTabsBar.height + DrawerLine.thickness;
    expect(tester.getRect(bar).height, high);

    // A file over them: both muted, the bar as high.
    await show(
      tester,
      FileTabs(files: [files[0]], shown: files[0]),
      conversation: true,
      conversationShown: true,
    );
    expect(fill(history), isNull, reason: 'the file over it');
    expect(words('Conversation'), muted(orange));
    expect(fill(console), isNull);
    expect(words('Console'), muted(indigo));
    expect(tester.getRect(bar).height, high);
    // The console's ground under a file, as no line.
    expect(lineColour(), ground);

    // A terminal with no agent has no History's, its console's indigo all
    // the same.
    await show(tester, const FileTabs(files: []));
    expect(console, findsOneWidget);
    expect(history, findsNothing);
    expect(fill(console), indigoSolid);

    // Over a page, its tab in the console's place wears none.
    await show(tester, FileTabs(files: [files[0]]), page: 'Workflow');
    final page = find.byKey(const ValueKey('file-tab-page'));
    expect(fill(page), ground);
    expect(words('Workflow'), scheme.onSurface);
    // Its page under it: the console's ground, as no line.
    expect(lineColour(), ground);

    // An item's page: its tab its block's colour, grey with none read or
    // chosen (task 238), no black, and its line under the tabs.
    await show(tester, const FileTabs(files: []), page: '#10 Payments');
    final plain = fill(page);
    await show(
      tester,
      const FileTabs(files: []),
      page: '#10',
      item: 'tracker:/Users/owner/work#10',
    );
    final grey = drawerLineColours(
      Theme.of(tester.element(page)).brightness,
      defaultSectionPaint,
    );
    expect(fill(page), isNot(plain));
    expect(fill(page), Color.alphaBlend(grey.fill, ground));
    expect(lineColour(), grey.line);
  });

  // «правая кнопка на табе Беседы должна вызывать контекстное меню Беседы»
  // (the owner's task 74, 2026-12-03); under the pointing hand, «на табе
  // Беседы, когда он наверху среди вкладок файлов тоже указатель палец»
  // (2026-11-28).
  testWidgets("a press on History's tab shows it, the console's the console, "
      "and the right button on History's opens its handle's menu", (
    tester,
  ) async {
    final history = find.byKey(const ValueKey('file-tab-history'));
    await show(
      tester,
      const FileTabs(files: []),
      conversation: true,
      conversationMenu: (context, close) => [
        const Text('the menu', key: ValueKey('the-menu')),
      ],
    );
    MouseCursor? cursorOf(Finder tab) => tester
        .widget<InkWell>(
          find.descendant(of: tab, matching: find.byType(InkWell)).first,
        )
        .mouseCursor;
    expect(cursorOf(history), SystemMouseCursors.click);
    expect(cursorOf(find.byKey(const ValueKey('file-tab-console'))), isNull);

    await tester.tap(history);
    await tester.tap(find.text('Console'));
    expect(pressed, [_conversation, null]);

    pressed.clear();
    await tester.tap(history, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('the-menu')), findsOneWidget);
    expect(pressed, isEmpty, reason: 'the menu, not a press');
  });

  // The owner's word of 2026-11-11: «у кнопки закрытия сделай выделение
  // при наведении».
  testWidgets('a close is lit while the pointer is on it', (tester) async {
    await show(
      tester,
      FileTabs(files: files.take(2).toList(), shown: files[0]),
      width: 1200,
    );
    final close = find.byType(BlockAction).first;
    BoxDecoration ground() =>
        tester
                .widget<DecoratedBox>(
                  find
                      .descendant(
                        of: find.ancestor(
                          of: close,
                          matching: find.byType(HoverGround),
                        ),
                        matching: find.byType(DecoratedBox),
                      )
                      .first,
                )
                .decoration
            as BoxDecoration;
    expect(ground().color, isNull);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(close));
    await tester.pump();
    final theme = Theme.of(tester.element(close));
    expect(ground().color, HoverGround.colour(theme));
  });

  // «цветные табы не могут слиться с серыми табами файлов. убирай. между
  // прикрепленными табами и закрываемыми сделай просто пространство» (the
  // owner's task 115, 2026-12-05); a line stood there from 2026-11-11.
  testWidgets('room, and no line, parts the files from the look and the '
      'tabs pinned', (tester) async {
    await show(tester, FileTabs(files: files, shown: files.last));
    for (final line in [
      'file-tabs-console-line',
      'file-tabs-look-line',
      'file-tabs-held-line',
      'file-tabs-done-line',
    ]) {
      expect(find.byKey(ValueKey(line)), findsNothing, reason: line);
    }
    final look = tester.getRect(
      find.byKey(const ValueKey('file-tabs-look-apart')),
    );
    expect(look.width, FileTabsBar.apart);
    expect(
      look.right,
      lessThanOrEqualTo(
        tester.getRect(find.byKey(const ValueKey('file-look-text'))).left,
      ),
    );
    final apart = tester.getRect(find.byKey(const ValueKey('file-tabs-apart')));
    expect(apart.width, FileTabsBar.apart);
    // «расстояние между вкладками сократи до 4pt» (the owner's task 115,
    // 2026-12-05).
    expect(FileTabsBar.apart, 4);
    expect(
      apart.left,
      greaterThanOrEqualTo(
        tester.getRect(find.byKey(const ValueKey('file-tab-console'))).right,
      ),
    );
    expect(
      tester.getRect(find.byKey(const ValueKey('file-tabs-strip'))).left,
      greaterThanOrEqualTo(apart.right),
    );
  });

  testWidgets('with nothing to close, no room follows the tabs pinned', (
    tester,
  ) async {
    await show(tester, const FileTabs(files: []), conversation: true);
    expect(find.byKey(const ValueKey('file-tabs-apart')), findsNothing);
  });

  testWidgets('a picture shown has no look to switch', (tester) async {
    const picture = '/Users/owner/work/shot.png';
    await show(tester, FileTabs(files: [files.first, picture], shown: picture));
    expect(find.text('Text'), findsNothing);
    expect(find.text('Source'), findsNothing);
    await show(
      tester,
      FileTabs(files: [files.first, picture], shown: files.first),
    );
    expect(find.text('Source'), findsOneWidget);
  });

  /// Task 394: an html file's looks are its page, as a browser draws it,
  /// and its source, and its changes while it has them.
  testWidgets(
    'a page shown switches between its page, its source and its changes',
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    (tester) async {
      const page = '/Users/owner/work/deck/local/deck.html';
      await show(tester, FileTabs(files: [files.first, page], shown: page));
      expect(find.text('Page'), findsOneWidget);
      expect(find.text('Text'), findsNothing);
      expect(find.text('Source'), findsOneWidget);
      expect(find.text('Changes'), findsNothing);
      await tester.tap(find.text('Source'));
      await tester.tap(find.text('Page'));
      expect(looks, [MdLook.source, MdLook.text]);

      await show(
        tester,
        FileTabs(files: [files.first, page], shown: page),
        changes: false,
      );
      expect(find.text('Changes'), findsOneWidget);
      await tester.tap(find.text('Changes'));
      expect(looks.last, MdLook.changes);
    },
  );

  /// Task 394, requirement 6: an html file's tab opens it in the browser,
  /// to show slides full screen; a Markdown file's has no such item.
  testWidgets(
    "an html file's tab, and only it, opens it in the browser",
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    (tester) async {
      const page = '/Users/owner/work/deck/local/deck.html';
      await show(
        tester,
        FileTabs(files: [files.first, page], shown: page),
        width: 1200,
      );

      await rightClick(tester, find.text('deck.html'));
      expect(find.text('Open in Browser'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Open in Browser')).dy,
        lessThan(tester.getTopLeft(find.text('Open in Code Editor')).dy),
      );
      await tester.tap(find.text('Open in Browser'));
      await tester.pumpAndSettle();
      expect(browsed, [page]);

      await rightClick(tester, find.text(files.first.split('/').last));
      expect(find.text('Open in Code Editor'), findsOneWidget);
      expect(find.text('Open in Browser'), findsNothing);
    },
  );

  testWidgets('a file with changes has their look last; one with none, '
      'none', (tester) async {
    const code = '/Users/owner/work/lib/main.dart';
    const tla = '/Users/owner/work/spec/Model.tla';
    List<String> switches() => [
      for (final key in ['text', 'source', 'changes'])
        if (find.byKey(ValueKey('file-look-$key')).evaluate().isNotEmpty) key,
    ];
    await show(tester, FileTabs(files: [files.first], shown: files.first));
    expect(switches(), ['text', 'source']);
    await show(
      tester,
      FileTabs(files: [files.first], shown: files.first),
      changes: false,
    );
    expect(switches(), ['text', 'source', 'changes']);
    expect(find.text('Changes'), findsOneWidget);
    await tester.tap(find.text('Changes'));
    expect(looks, [MdLook.changes]);
    // A code file had no switch: its source, and its changes.
    await show(tester, const FileTabs(files: [code], shown: code));
    expect(switches(), isEmpty);
    await show(
      tester,
      const FileTabs(files: [code], shown: code),
      changes: true,
    );
    expect(switches(), ['source', 'changes']);
    await tester.tap(find.text('Source'));
    expect(looks, [MdLook.source]);
    await show(
      tester,
      const FileTabs(files: [tla], shown: tla),
      changes: false,
    );
    expect(switches(), ['text', 'source', 'changes']);
    expect(find.text('Symbols'), findsOneWidget);
  });

  /// Carries the tab of [from] by the mouse [by] across, in steps, and lets
  /// it go.
  Future<void> carry(WidgetTester tester, String from, double by) async {
    final mouse = await tester.startGesture(
      tester.getCenter(find.text(from)),
      kind: PointerDeviceKind.mouse,
    );
    for (var step = 1; step <= 10; step++) {
      await mouse.moveBy(Offset(by / 10, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await mouse.up();
    await tester.pumpAndSettle();
  }

  // The owner's word of 2026-11-12: «сделать перенос вкладов файлов».
  testWidgets("a file's tab carried past two others goes after them", (
    tester,
  ) async {
    await show(
      tester,
      FileTabs(files: files.take(4).toList(), shown: files[1]),
      width: 1200,
    );
    final width = tester.getRect(find.byKey(ValueKey(files[1]))).width;
    await carry(tester, 'file-0.md', width * 2);
    expect(moved, [(files[0], 2)]);
    expect(pressed, isEmpty, reason: 'a carry is no press');
  });

  testWidgets('a tab carried left of the first file goes first', (
    tester,
  ) async {
    await show(
      tester,
      FileTabs(files: files.take(3).toList(), shown: files[0]),
      width: 1200,
    );
    final width = tester.getRect(find.byKey(ValueKey(files[1]))).width;
    await carry(tester, 'file-2.md', -width * 4);
    expect(moved, [(files[2], 0)]);
    expect(
      tester.getRect(find.text('Console')).right,
      lessThanOrEqualTo(tester.getRect(find.text('file-0.md')).left),
      reason: "the console's tab stays where it was",
    );
  });

  testWidgets('a press that does not move shows the tab', (tester) async {
    await show(
      tester,
      FileTabs(files: files.take(3).toList(), shown: files[0]),
      width: 1200,
    );
    await tester.tap(find.text('file-2.md'), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(pressed, [files[2]]);
    expect(moved, isEmpty);
  });

  // Task 238: «Каждая задача и каждый эпик — своя вкладка», «У каждой
  // вкладки эпика, задачи и выпуска есть крестик», «На табе только
  // номер», «Цвет вкладки и её текста — цвет блока панели».
  group('tracker items', () {
    String task(int number) => 'tracker:/Users/owner/work#$number';
    SectionPaint chosen(SectionHue hue) =>
        SectionPaint(hue: hue, step: 0, byOwner: true);
    Finder closeOf(String label) => find.descendant(
      of: find.ancestor(of: find.text(label), matching: find.byType(InkWell)),
      matching: find.byType(BlockAction),
    );
    const groups = [
      'file-tabs-tasks',
      'file-tabs-epicTasks',
      'file-tabs-pages',
      'file-tabs-done',
      'file-tabs-epics',
    ];
    // The blocks as the owner chose them in the mock: In progress yellow,
    // Backlog green, Deferred muted sky, Releases red, the Archive grey.
    const blocks = {
      CompactBlockKind.trackerWorking: DrawerColour.hue(SectionHue.yellow),
      CompactBlockKind.trackerBacklog: DrawerColour.hue(SectionHue.green),
      CompactBlockKind.trackerDeferred: DrawerColour.hue(SectionHue.mutedSky),
      CompactBlockKind.trackerReleases: DrawerColour.hue(SectionHue.red),
    };

    // Task 599: «мне нужно во вкладках между номер задачи и название
    // поместить эти поля», on the tab itself «без названия».
    group('important fields', () {
      final tickets = trackerFieldJson('tickets', 'text', important: true);
      final mr = trackerFieldJson('mr', 'text', important: true);
      final fielded = {
        ..._workflow,
        'epic_fields': [tickets],
        'types': [
          trackerTypeJson(
            'feature',
            fields: [tickets, mr, trackerFieldJson('note', 'text')],
          ),
          trackerTypeJson(
            'colleague',
            fields: [
              trackerFieldJson('who', 'text', important: true),
              tickets,
              mr,
            ],
          ),
          trackerTypeJson(
            'post',
            fields: [trackerFieldJson('day', 'date', important: true)],
          ),
        ],
      };
      Map<String, Object?> typed(
        int number,
        String type,
        Map<String, String> fields,
      ) => {..._item(number), 'type': type, 'fields': fields};

      testWidgets('stand after the number in the order declared, and between '
          'it and the title where the title is', (tester) async {
        final book = await trackerOf(tester, [
          typed(41, 'feature', {
            'mr': '!2409',
            'tickets': 'TT-3279',
            'note': 'quiet',
          }),
          typed(52, 'colleague', {
            'who': 'Ruslan',
            'tickets': 'TT-3406',
            'mr': '!2461',
          }),
          typed(53, 'feature', {'mr': '!2470'}),
          typed(60, 'feature', {'note': 'quiet'}),
          typed(61, 'post', {'day': 'soon'}),
          {
            ..._epic(38),
            'fields': {'tickets': 'TT-3000'},
          },
          _release(5),
        ], workflow: fielded);
        final words = lookupAppLocalizations(const Locale('en'));
        String short(int number) =>
            trackerTabShortLabel(words, book, task(number));
        String whole(int number) => trackerTabLabel(words, book, task(number));
        expect(short(41), '#41 TT-3279 !2409');
        expect(short(52), '#52 Ruslan TT-3406 !2461');
        expect(short(53), '#53 !2470', reason: 'an empty field takes no room');
        expect(short(60), '#60', reason: 'a field not important');
        expect(short(61), '#61 soon', reason: 'a bad value as written');
        expect(short(38), 'Epic #38 TT-3000');
        expect(short(5), 'Release #5');
        expect(whole(41), '#41 TT-3279 !2409 Task 41');
        expect(whole(60), '#60 Task 60');
        expect(whole(38), '#38 TT-3000 Epic 38');
        expect(
          trackerTabTip(words, book, task(41)),
          startsWith('#41 TT-3279 !2409 Task 41'),
        );

        await show(
          tester,
          FileTabs(files: [task(41), task(60)], shown: task(41)),
          width: 900,
          tracker: book,
        );
        expect(find.text('#41'), findsOneWidget);
        expect(find.text(' TT-3279 !2409'), findsOneWidget);
        expect(find.text('#60'), findsOneWidget);
        expect(find.textContaining('Task'), findsNothing);
      });

      bool cut(WidgetTester tester, String text) => tester
          .renderObject<RenderParagraph>(
            find.descendant(
              of: find.text(text),
              matching: find.byType(RichText),
            ),
          )
          .didExceedMaxLines;

      testWidgets('are cut where the tab alone is wider than the bar, the '
          'number and the close never', (tester) async {
        final long = List.generate(30, (i) => 'TT-${3000 + i}').join(', ');
        final book = await trackerOf(tester, [
          typed(599, 'feature', {'tickets': long}),
          {
            ..._epic(38),
            'fields': {'tickets': long},
          },
        ], workflow: fielded);
        for (final (path, number) in [
          (task(599), '#599'),
          (task(38), 'Epic #38'),
        ]) {
          // To where the number and the close alone fill the strip.
          for (var width = 1000.0; width >= 250; width -= 7) {
            await show(
              tester,
              FileTabs(files: [path], shown: path),
              width: width,
              tracker: book,
            );
            final reason = '$number at $width';
            expect(tester.takeException(), isNull, reason: reason);
            expect(cut(tester, number), isFalse, reason: reason);
            expect(
              tester.getRect(closeOf(number)).right,
              lessThanOrEqualTo(width),
              reason: reason,
            );
          }
        }
      });

      // The review of task 599, finding 1: with no fields to cut, the room for
      // them cut the number.
      testWidgets('with none the label stands whole in every width', (
        tester,
      ) async {
        final book = await trackerOf(tester, [
          typed(599, 'feature', const {}),
          _epic(38),
          _release(5),
        ], workflow: fielded);
        final words = lookupAppLocalizations(const Locale('en'));
        for (final path in [
          task(599),
          task(38),
          task(5),
          trackerChangesTabPath('/Users/owner/work', 599),
        ]) {
          final label = trackerTabNumber(words, book, path);
          for (var width = 1000.0; width >= 250; width -= 7) {
            await show(
              tester,
              FileTabs(files: [path], shown: path),
              width: width,
              tracker: book,
            );
            expect(cut(tester, label), isFalse, reason: '$label at $width');
          }
        }
      });

      testWidgets("are cut on the item's own page, first on the bar, and "
          'leave the others their room', (tester) async {
        final long = List.generate(30, (i) => 'TT-${3000 + i}').join(', ');
        final book = await trackerOf(tester, [
          typed(599, 'feature', {'tickets': long}),
        ], workflow: fielded);
        final words = lookupAppLocalizations(const Locale('en'));
        for (final others in [const <String>[], files]) {
          for (var width = 1000.0; width >= 260; width -= 7) {
            await show(
              tester,
              FileTabs(files: others),
              width: width,
              page: trackerTabShortLabel(words, book, task(599)),
              item: task(599),
              tracker: book,
            );
            final reason = '${others.length} others at $width';
            expect(tester.takeException(), isNull, reason: reason);
            expect(cut(tester, '#599'), isFalse, reason: reason);
            final close = tester.getRect(closeOf('#599'));
            expect(close.right, lessThanOrEqualTo(width), reason: reason);
            if (others.isEmpty) continue;
            expect(
              tester
                  .getSize(find.byKey(const ValueKey('file-tabs-strip')))
                  .width,
              greaterThanOrEqualTo(FileTabsBar.least),
              reason: reason,
            );
          }
        }
      });
    });

    testWidgets('each item is a tab of its own with a close, named by its '
        'number, an epic and a release by their kind too, never a group', (
      tester,
    ) async {
      final book = await trackerOf(tester, [
        {..._epic(20), 'session': 'lead'},
        {..._item(21, status: 'working', stage: 'build'), 'epic': 20},
        {..._item(22), 'epic': 20},
        {..._item(23, status: 'done'), 'epic': 20},
        _item(30, status: 'working'),
        _release(5),
      ]);
      final tabs = FileTabs(
        files: [task(20), task(21), task(30), task(5), task(22), task(23)],
        shown: task(21),
        held: [task(20), task(21), task(30), task(5)],
      );
      for (final width in [1600.0, 300.0]) {
        await show(tester, tabs, width: width, tracker: book);
        for (final group in groups) {
          expect(find.byKey(ValueKey(group)), findsNothing, reason: group);
        }
        expect(find.textContaining('Task 2'), findsNothing, reason: 'no title');
        expect(find.textContaining('Build'), findsNothing, reason: 'no stage');
      }
      await show(tester, tabs, width: 1600, tracker: book);
      for (final label in [
        'Epic #20',
        '#21',
        '#30',
        'Release #5',
        '#22',
        '#23',
      ]) {
        expect(find.text(label), findsOneWidget, reason: label);
        expect(closeOf(label), findsOneWidget, reason: label);
      }
      await tester.tap(closeOf('#21'), kind: PointerDeviceKind.mouse);
      await tester.pump();
      expect(closed, [task(21)]);
      await tester.tap(closeOf('Epic #20'), kind: PointerDeviceKind.mouse);
      await tester.pump();
      expect(closed, [task(21), task(20)]);
      expect(pressed, isEmpty);

      // One alone has its number all the same.
      await show(
        tester,
        FileTabs(files: [task(30)], held: [task(30)]),
        tracker: book,
      );
      expect(find.text('#30'), findsOneWidget);
      await show(
        tester,
        FileTabs(files: [task(20)], held: [task(20)]),
        tracker: book,
      );
      expect(find.text('Epic #20'), findsOneWidget);
    });

    testWidgets("the pointer on an item's tab names its number, title and "
        'stage', (tester) async {
      final book = await trackerOf(tester, [
        _item(13, status: 'working', stage: 'build'),
        _item(14),
        _release(5),
      ]);
      await show(
        tester,
        FileTabs(files: [task(13), task(14), task(5)], held: [task(13)]),
        width: 1200,
        tracker: book,
      );
      expect(find.byTooltip('#13 Task 13 · Build'), findsOneWidget);
      expect(find.byTooltip('#14 Task 14'), findsOneWidget);
      expect(find.byTooltip('#5 Release 5'), findsOneWidget);
    });

    testWidgets('the epics stand first, the items held after, then the '
        'others, then the files, as orderOf says', (tester) async {
      final book = await trackerOf(tester, [
        _item(13, status: 'working'),
        {..._epic(20), 'session': 'lead'},
        _item(14),
      ]);
      final tabs = FileTabs(
        files: [task(13), task(20), files[0], task(14), files[1]],
        shown: files[0],
        held: [task(13), task(20)],
      );
      await show(tester, tabs, width: 1600, tracker: book);
      final order = FileTabsBar.orderOf(tabs, book);
      expect(order, [task(20), task(13), task(14), files[0], files[1]]);
      final lefts = [
        for (final label in [
          'Epic #20',
          '#13',
          '#14',
          'file-0.md',
          'file-1.md',
        ])
          tester.getRect(find.text(label)).left,
      ];
      expect(lefts, [...lefts]..sort(), reason: 'in that order on the bar');
    });

    testWidgets("an item's tab and its words wear the colour of its block, "
        'held or not, and grey with none chosen', (tester) async {
      final book = await trackerOf(tester, [
        _item(13, status: 'working', stage: 'build'),
        _item(14),
        {..._item(15), 'status': 'deferred'},
        _item(16, status: 'done'),
        _item(17, status: 'working'),
        _release(5),
      ]);
      final tabs = FileTabs(
        files: [task(13), task(14), task(15), task(16), task(17), task(5)],
        shown: task(14),
        held: [task(13)],
      );
      await show(tester, tabs, width: 1600, tracker: book, blocks: blocks);
      final yellow = chosen(SectionHue.yellow);
      expect(wordsOf(tester, '#13'), muted(tester, yellow), reason: 'held');
      expect(wordsOf(tester, '#17'), muted(tester, yellow), reason: 'not held');
      expect(fillOf(tester, '#17'), isNull);
      expect(fillOf(tester, '#14'), solid(tester, chosen(SectionHue.green)));
      expect(
        lineOf(tester),
        drawerLineColours(Brightness.light, chosen(SectionHue.green)).line,
        reason: 'the line under the tabs in the colour of the one shown',
      );
      expect(
        wordsOf(tester, '#15'),
        muted(tester, chosen(SectionHue.mutedSky)),
      );
      expect(wordsOf(tester, '#16'), muted(tester, defaultSectionPaint));
      expect(
        wordsOf(tester, 'Release #5'),
        muted(tester, chosen(SectionHue.red)),
      );

      // A window whose blocks wear no colour: every item's tab grey.
      await show(tester, tabs, width: 1600, tracker: book, blocks: const {});
      for (final label in ['#13', '#15', '#17', 'Release #5']) {
        expect(
          wordsOf(tester, label),
          muted(tester, defaultSectionPaint),
          reason: label,
        );
      }
      expect(fillOf(tester, '#14'), solid(tester, defaultSectionPaint));
    });

    // «кнопка закрытия вкладки должна соответствовать цвету вкладки» (the
    // owner's task 444, 2026-12-22): it was the quiet grey on every tab.
    testWidgets("an item's tab's close wears the colour of the tab's words, "
        "a file's the quiet grey", (tester) async {
      final book = await trackerOf(tester, [
        _item(13, status: 'working', stage: 'build'),
        _item(14),
        {..._item(180), 'status': 'deferred'},
      ]);
      Color crossOf(String label) => IconTheme.of(
        tester.element(
          find.descendant(of: closeOf(label), matching: find.byType(AgentMark)),
        ),
      ).color!;
      final tabs = FileTabs(
        files: [task(13), task(14), files[0]],
        shown: task(14),
      );
      for (final painted in [
        blocks,
        const <CompactBlockKind, DrawerColour>{},
      ]) {
        await show(tester, tabs, width: 1600, tracker: book, blocks: painted);
        for (final label in ['#13', '#14']) {
          expect(crossOf(label), wordsOf(tester, label), reason: label);
        }
        expect(
          crossOf('#13'),
          isNot(crossOf('#14')),
          reason: 'one on the bar, one on its fill',
        );
        final theme = Theme.of(tester.element(bar));
        expect(
          crossOf('file-0.md'),
          quieted(theme, theme.textTheme.labelSmall)!.color,
        );
      }

      await show(
        tester,
        const FileTabs(files: []),
        page: '#180',
        item: task(180),
        tracker: book,
        blocks: blocks,
      );
      expect(crossOf('#180'), wordsOf(tester, '#180'));
    });

    // «закрытая задача цвета архива, полоса эпика остаётся его цвета» (the
    // owner's task 360, 2026-12-15): a task closed wears the Archive's
    // colour at once, wherever its epic stands, in the list still or in the
    // archive already.
    testWidgets("a closed task's tab wears the Archive's colour whatever "
        'the block of its epic, its epic and the open ones theirs', (
      tester,
    ) async {
      final book = await trackerOf(
        tester,
        [
          {..._epic(20), 'session': 'lead'},
          {..._item(21, status: 'done'), 'epic': 20},
          {..._item(22, status: 'dropped'), 'epic': 20},
          {..._item(23), 'epic': 20},
          _epic(30),
          {..._item(31, status: 'done'), 'epic': 30},
        ],
        archive: [
          for (final (number, epic) in [(24, 20), (32, 30)])
            {
              'number': number,
              'kind': 'task',
              'status': 'done',
              'title': 'Task $number',
              'epic': epic,
              'path': '$epic-task/$number-task',
              'created': '2026-11-19T15:40:00+05:00',
              'closed': '2026-11-30T14:02:11+05:00',
              'commit': 'c0ffee12',
            },
        ],
      );
      expect(book.archived(_project, 24), isNotNull);
      const closedOnes = [21, 22, 24, 31, 32];
      const withArchive = {
        ...blocks,
        CompactBlockKind.trackerArchive: DrawerColour.hue(SectionHue.pink),
      };
      final files = [
        for (final number in [20, 23, 30, ...closedOnes]) task(number),
      ];
      await show(
        tester,
        FileTabs(files: files, shown: task(20)),
        width: 1600,
        tracker: book,
        blocks: withArchive,
      );
      final pink = chosen(SectionHue.pink);
      for (final number in closedOnes) {
        expect(
          wordsOf(tester, '#$number'),
          muted(tester, pink),
          reason: '#$number',
        );
      }
      final yellow = chosen(SectionHue.yellow);
      expect(fillOf(tester, 'Epic #20'), solid(tester, yellow));
      expect(wordsOf(tester, '#23'), muted(tester, yellow));
      expect(
        wordsOf(tester, 'Epic #30'),
        muted(tester, chosen(SectionHue.green)),
      );
      for (final number in [21, 24]) {
        await show(
          tester,
          FileTabs(files: files, shown: task(number)),
          width: 1600,
          tracker: book,
          blocks: withArchive,
        );
        expect(
          lineOf(tester),
          drawerLineColours(Brightness.light, pink).line,
          reason: '#$number',
        );
      }
    });

    // «убери показ карточки задачи из Беседы, из Задачи, из таба Задачи»
    // (the owner's task 115, 2026-12-05).
    testWidgets("resting on an item's tab opens no card", (tester) async {
      final book = await trackerOf(tester, [_item(13, status: 'working')]);
      await show(
        tester,
        FileTabs(files: [task(13), files[0]], held: [task(13)]),
        width: 1200,
        tracker: book,
      );
      final mouse = await hover(tester, find.text('#13'));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(TrackerTaskCard), findsNothing);
      await mouse.moveTo(const Offset(1100, 150));
      await tester.pump(const Duration(milliseconds: 300));
    });

    testWidgets("an item's tab offers no colour of its own", (tester) async {
      final book = await trackerOf(tester, [_item(13, status: 'working')]);
      await show(
        tester,
        FileTabs(files: [task(13)], held: [task(13)]),
        tracker: book,
        chosen: const {},
        blocks: blocks,
      );
      await rightClick(tester, find.text('#13'));
      expect(find.byType(PaletteStrip), findsNothing);
      expect(find.text('Open in Code Editor'), findsOneWidget);
    });

    // «Вид», 3: «Слева закреплены Консоль и Беседа..., справа — группа
    // «Файлы N»... Между ними прокручиваются вкладки пунктов».
    testWidgets('items with no room scroll whole beside the Conversation, '
        'the files after them', (tester) async {
      final book = await trackerOf(tester, [
        {..._epic(207), 'session': 'lead'},
        for (final number in [237, 238, 195, 213])
          {..._item(number, status: 'working'), 'epic': 207},
      ]);
      final items = [task(207), task(237), task(238), task(195), task(213)];
      final tabs = FileTabs(
        files: [...items, ...files.take(3)],
        shown: items[0],
        held: items,
      );
      await show(tester, tabs, width: 600, tracker: book, conversation: true);
      expect(tester.takeException(), isNull);
      final strip = find.byKey(const ValueKey('file-tabs-strip'));
      expect(strip, findsOneWidget);
      expect(
        find.descendant(of: strip, matching: find.byType(Scrollable)),
        findsOneWidget,
      );
      final view = tester.getRect(strip);
      expect(
        view.left,
        greaterThanOrEqualTo(tester.getRect(find.text('Conversation')).right),
      );
      // Every item built is whole, none cut.
      for (final label in ['Epic #207', '#237', '#238', '#195', '#213']) {
        final words = find.text(label, skipOffstage: false);
        if (words.evaluate().isEmpty) continue;
        expect(
          tester.renderObject<RenderParagraph>(words).didExceedMaxLines,
          isFalse,
          reason: label,
        );
      }
      // At its start, the fade at the right edge alone.
      expect(find.byKey(const ValueKey('file-tabs-fade-right')), findsOne);

      // The wheel of a mouse turns the strip sideways.
      final scrollable = tester.state<ScrollableState>(
        find.descendant(of: strip, matching: find.byType(Scrollable)),
      );
      final before = scrollable.position.pixels;
      final mouse = TestPointer(1, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(mouse.hover(tester.getCenter(strip)));
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, 40)));
      await tester.pump();
      expect(scrollable.position.pixels, greaterThan(before));
      // The fades are read off the strip laid, and drawn a frame later.
      await tester.pump();
      expect(find.byKey(const ValueKey('file-tabs-fade-both')), findsOne);
      // As far as it goes: the fade at the left edge alone.
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, 2000)));
      await tester.pump();
      expect(scrollable.position.pixels, scrollable.position.maxScrollExtent);
      await tester.pump();
      expect(find.byKey(const ValueKey('file-tabs-fade-left')), findsOne);
      expect(
        tester.getRect(find.byKey(ValueKey(files[2]))).right,
        closeTo(view.right, 0.5),
        reason: 'the files last, in the same strip',
      );
    });

    testWidgets('a trackpad turns the strip sideways', (tester) async {
      final numbers = [1, 2, 3, 4, 5, 6];
      final book = await trackerOf(tester, [
        for (final number in numbers) _item(number),
      ]);
      final items = [for (final number in numbers) task(number)];
      await show(
        tester,
        FileTabs(files: items, shown: items.first),
        width: 300,
        tracker: book,
      );
      final strip = find.byKey(const ValueKey('file-tabs-strip'));
      final scrollable = tester.state<ScrollableState>(
        find.descendant(of: strip, matching: find.byType(Scrollable)),
      );
      final pad = await tester.startGesture(
        tester.getCenter(strip),
        kind: PointerDeviceKind.trackpad,
      );
      for (var step = 1; step <= 5; step++) {
        await pad.panZoomUpdate(
          tester.getCenter(strip),
          pan: Offset(-20.0 * step, 0),
        );
        await tester.pump();
      }
      await pad.panZoomEnd();
      await tester.pumpAndSettle();
      expect(scrollable.position.pixels, greaterThan(0));
    });

    testWidgets('the tab shown is brought into sight, clear of the fade', (
      tester,
    ) async {
      final numbers = [1, 2, 3, 4, 5, 6, 7, 8];
      final book = await trackerOf(tester, [
        for (final number in numbers) _item(number),
      ]);
      final items = [for (final number in numbers) task(number)];
      final strip = find.byKey(const ValueKey('file-tabs-strip'));
      Rect tabOf(String label) => tester.getRect(
        find
            .ancestor(of: find.text(label), matching: find.byType(InkWell))
            .first,
      );
      await show(
        tester,
        FileTabs(files: items, shown: items.first),
        width: 300,
        tracker: book,
      );
      expect(
        find.text('#8').evaluate().isEmpty ||
            tester.getRect(find.text('#8')).left > 300,
        isTrue,
        reason: 'out of sight at first',
      );
      for (final (index, label) in [(7, '#8'), (4, '#5'), (1, '#2')]) {
        await show(
          tester,
          FileTabs(files: items, shown: items[index]),
          width: 300,
          tracker: book,
        );
        final view = tester.getRect(strip);
        final shown = tabOf(label);
        expect(shown.left, greaterThanOrEqualTo(view.left), reason: label);
        expect(shown.right, lessThanOrEqualTo(view.right), reason: label);
        // Brought exactly as far as it must: the last to the very edge, the
        // others, come in from the left, the fade's width clear of it.
        switch (label) {
          case '#8':
            expect(shown.right, closeTo(view.right, 0.01), reason: label);
          case _:
            expect(
              shown.left,
              closeTo(view.left + FileTabsBar.fade, 0.01),
              reason: label,
            );
        }
      }
    });

    // «Вид», 3, «при открытии из панели, по `#N`»: the review of task 238,
    // finding 1 — the tab shown, scrolled out of sight, stayed there when
    // asked for again, the bar the same.
    testWidgets('the tab shown, scrolled away, is brought back when asked '
        'for, and stays scrolled otherwise', (tester) async {
      final numbers = [1, 2, 3, 4, 5, 6, 7, 8];
      final book = await trackerOf(tester, [
        for (final number in numbers) _item(number),
      ]);
      final items = [for (final number in numbers) task(number)];
      final asks = ValueNotifier(0);
      addTearDown(asks.dispose);
      final tabs = FileTabs(files: items, shown: items.first);
      await show(tester, tabs, width: 300, tracker: book, reveals: asks);
      final scroll = tester
          .state<ScrollableState>(
            find.descendant(
              of: find.byKey(const ValueKey('file-tabs-strip')),
              matching: find.byType(Scrollable),
            ),
          )
          .position;
      expect(scroll.pixels, 0);
      final end = scroll.maxScrollExtent;
      expect(end, greaterThan(0));
      scroll.jumpTo(end);
      await tester.pump();

      // Built again as it was, asked for nothing: the owner's scroll kept.
      await show(tester, tabs, width: 300, tracker: book, reveals: asks);
      expect(scroll.pixels, end);

      asks.value++;
      await tester.pump();
      expect(scroll.pixels, 0);
    });

    // Сверка с макетом 238, кадр 4в: подсчёт по ширинам, округлённым
    // вверх, ставил вкладку на 3.6 pt мимо — ошибка копилась с каждой
    // вкладкой слева от неё.
    testWidgets('a tab brought into sight stands where it is laid, '
        'whatever its words measure', (tester) async {
      final numbers = [201, 202, 203, 204, 205, 206, 207, 208];
      final book = await trackerOf(tester, [
        for (final number in numbers) _item(number),
      ]);
      final items = [for (final number in numbers) task(number)];
      final strip = find.byKey(const ValueKey('file-tabs-strip'));
      Rect tabOf(String label) => tester.getRect(
        find
            .ancestor(of: find.text(label), matching: find.byType(InkWell))
            .first,
      );
      await show(
        tester,
        FileTabs(files: items, shown: items.first),
        width: 300,
        tracker: book,
        textScale: 1.07,
      );
      await show(
        tester,
        FileTabs(files: items, shown: items[6]),
        width: 300,
        tracker: book,
        textScale: 1.07,
      );
      final view = tester.getRect(strip);
      expect(tabOf('#207').right, closeTo(view.right - FileTabsBar.fade, 0.01));
    });

    testWidgets('room parts the Conversation from the items, and the items '
        'from the files', (tester) async {
      final book = await trackerOf(tester, [_item(13, status: 'working')]);
      await show(
        tester,
        FileTabs(files: [task(13), files[0]], held: [task(13)]),
        width: 1200,
        tracker: book,
        conversation: true,
      );
      final first = tester.getRect(
        find.byKey(const ValueKey('file-tabs-apart')),
      );
      expect(first.width, FileTabsBar.apart);
      expect(
        first.left,
        greaterThanOrEqualTo(tester.getRect(find.text('Conversation')).right),
      );
      final second = tester.getRect(
        find.byKey(const ValueKey('file-tabs-items-apart')),
      );
      expect(second.width, FileTabsBar.apart);
      expect(
        second.left,
        greaterThanOrEqualTo(tester.getRect(find.text('#13')).right),
      );
      expect(
        tester.getRect(find.text('file-0.md')).left,
        greaterThanOrEqualTo(second.right),
      );
    });

    testWidgets("an item's page has its own tab first with a close, in its "
        "block's colour", (tester) async {
      final book = await trackerOf(tester, [
        {..._item(180), 'status': 'deferred'},
      ]);
      await show(
        tester,
        const FileTabs(files: []),
        page: '#180',
        item: task(180),
        tracker: book,
        blocks: blocks,
      );
      final mutedSky = chosen(SectionHue.mutedSky);
      expect(fillOf(tester, '#180'), solid(tester, mutedSky));
      expect(
        lineOf(tester),
        drawerLineColours(Brightness.light, mutedSky).line,
      );
      expect(find.byTooltip('#180 Task 180'), findsOneWidget);
      await tester.tap(closeOf('#180'), kind: PointerDeviceKind.mouse);
      await tester.pump();
      expect(pagesClosed, 1);
      expect(pressed, isEmpty);
      // A section's page has none.
      await show(tester, const FileTabs(files: []), page: 'Workflow');
      expect(closeOf('Workflow'), findsNothing);
    });

    // Task 41: a project's page goes by its first tab's close as well.
    testWidgets("a project's page has a close on its first tab", (
      tester,
    ) async {
      await show(
        tester,
        const FileTabs(files: []),
        page: 'Project',
        pageCloses: true,
      );
      await tester.tap(closeOf('Project'), kind: PointerDeviceKind.mouse);
      await tester.pump();
      expect(pagesClosed, 1);
      expect(pressed, isEmpty);
    });

    testWidgets('an item held is not carried; another, among the items, is', (
      tester,
    ) async {
      final book = await trackerOf(tester, [
        _item(13, status: 'working'),
        _item(14),
        _item(15),
      ]);
      await show(
        tester,
        FileTabs(
          files: [task(13), task(14), files[0], task(15)],
          shown: files[0],
          held: [task(13)],
        ),
        width: 1600,
        tracker: book,
      );
      final width = tester.getRect(find.text('#14')).width + 40;
      await carry(tester, '#13', width * 3);
      expect(moved, isEmpty);
      await carry(tester, '#15', -width * 2);
      expect(moved, [(task(15), 1)]);
      expect(
        tester.getRect(find.text('#13')).right,
        lessThanOrEqualTo(tester.getRect(find.text('#14')).left),
      );
    });
  });

  // «по правой кнопке на табе дай меню, где можно будет поменять цвет таба.
  // цвет таба влияет на обе разделительные полосы (над шапкой и под
  // шапкой), на цвет табов фильтров» (the owner's task 115, 2026-12-05):
  // one colour a kind for the window, on every tab.
  group("a tab's colour", () {
    SectionPaint chosen(SectionHue hue) =>
        SectionPaint(hue: hue, step: 0, byOwner: true);

    testWidgets("the console's tab offers its colour on the right button, "
        'which it and the line under the tabs wear', (tester) async {
      await show(tester, const FileTabs(files: []), chosen: const {});
      expect(
        lineOf(tester),
        drawerLineColours(Brightness.light, consolePaint).line,
      );

      await rightClick(tester, find.text('Console'));
      final strip = find.byType(PaletteStrip);
      expect(strip, findsOneWidget);
      expect(tester.widget<PaletteStrip>(strip).ringed, SectionHue.indigo);
      expect(find.byKey(const Key('consoleTab-colour-default')), findsNothing);

      await tester.tap(find.byKey(const Key('consoleTab-colour-red')));
      await tester.pumpAndSettle();
      expect(strip, findsNothing, reason: 'closed');
      final red = chosen(SectionHue.red);
      expect(fillOf(tester, 'Console'), solid(tester, red));
      expect(lineOf(tester), drawerLineColours(Brightness.light, red).line);

      await rightClick(tester, find.text('Console'));
      expect(tester.widget<PaletteStrip>(strip).ringed, SectionHue.red);
      await tester.tap(find.byKey(const Key('consoleTab-colour-default')));
      await tester.pumpAndSettle();
      expect(fillOf(tester, 'Console'), solid(tester, consolePaint));
    });

    testWidgets("a page's tab and a window with no colours to choose offer "
        'none', (tester) async {
      await show(tester, const FileTabs(files: []), page: 'Workflow');
      await rightClick(tester, find.text('Workflow'));
      expect(find.byType(PaletteStrip), findsNothing);
      await show(tester, const FileTabs(files: []));
      await rightClick(tester, find.text('Console'));
      expect(find.byType(PaletteStrip), findsNothing);
    });

    testWidgets("History's tab wears the colour chosen for it", (tester) async {
      await show(
        tester,
        const FileTabs(files: []),
        conversation: true,
        conversationShown: true,
        chosen: {
          DrawerKind.historyTab: const DrawerColour.hue(SectionHue.teal),
        },
      );
      final teal = chosen(SectionHue.teal);
      expect(fillOf(tester, 'Conversation'), solid(tester, teal));
      expect(lineOf(tester), drawerLineColours(Brightness.light, teal).line);
    });

    test("a hue's muted one is the second row's, the grey and a muted hue "
        'their own', () {
      expect(SectionHue.red.mutedOne, SectionHue.mutedRed);
      expect(SectionHue.sky.mutedOne, SectionHue.mutedSky);
      expect(SectionHue.pink.mutedOne, SectionHue.mutedPink);
      expect(SectionHue.grey.mutedOne, SectionHue.grey);
      expect(SectionHue.mutedTeal.mutedOne, SectionHue.mutedTeal);
    });
  });

  // Task 577: «чтобы файлы во вкладках не группировались, пусть уезжают за
  // край» (the owner, 2026-12-27).
  group('files past the edge', () {
    String task(int number) => 'tracker:/Users/owner/work#$number';
    final strip = find.byKey(const ValueKey('file-tabs-strip'));
    ScrollPosition scrollOf(WidgetTester tester) => tester
        .state<ScrollableState>(
          find.descendant(of: strip, matching: find.byType(Scrollable)),
        )
        .position;
    Rect tabOf(WidgetTester tester, String path) =>
        tester.getRect(find.byKey(ValueKey(path), skipOffstage: false));
    void expectInSight(WidgetTester tester, String path) {
      final view = tester.getRect(strip);
      final tab = tabOf(tester, path);
      expect(tab.left, greaterThanOrEqualTo(view.left - 0.5), reason: path);
      expect(tab.right, lessThanOrEqualTo(view.right + 0.5), reason: path);
    }

    /// Files by names as wide as asked, in letters.
    List<String> named(List<int> letters) => [
      for (final (index, count) in letters.indexed)
        '/Users/owner/${String.fromCharCode(97 + index) * count}.md',
    ];

    testWidgets('each stands as a tab of its own, whole, the strip scrolling', (
      tester,
    ) async {
      await show(tester, FileTabs(files: files, shown: files[10]));
      expect(tester.takeException(), isNull);
      for (final path in files) {
        final name = find.text(path.split('/').last, skipOffstage: false);
        expect(name, findsOne);
        expect(
          tester.renderObject<RenderParagraph>(name).didExceedMaxLines,
          isFalse,
          reason: path,
        );
      }
      expectInSight(tester, files[10]);
      expect(find.byKey(const ValueKey('file-tabs-fade-both')), findsOne);
      expect(find.textContaining('Files 20'), findsNothing);
    });

    testWidgets('the last, far past the edge and wider than the rest, is '
        'brought into sight at once', (tester) async {
      final paths = named([
        for (var i = 0; i < 15; i++) 1,
        for (var i = 0; i < 5; i++) 24,
      ]);
      await show(tester, FileTabs(files: paths, shown: paths.first));
      await show(tester, FileTabs(files: paths, shown: paths.last));
      expectInSight(tester, paths.last);
      expect(scrollOf(tester).extentAfter, closeTo(0, 0.5));
    });

    testWidgets('the one shown stays in sight as the strip narrows', (
      tester,
    ) async {
      final tabs = FileTabs(files: files, shown: files.last);
      await show(tester, tabs, width: 700, changes: null);
      expectInSight(tester, files.last);
      // «Changes» comes up beside the looks, then the window narrows.
      await show(tester, tabs, width: 700, changes: false);
      expectInSight(tester, files.last);
      await show(tester, tabs, changes: false);
      expectInSight(tester, files.last);
    });

    // The review of task 577, finding 1: narrower in every frame, as a
    // window's edge is carried, the strip lost the tab at once.
    testWidgets('the one shown stays in sight as the strip narrows in every '
        'frame', (tester) async {
      for (final step in [1, 3, 10, 30]) {
        await show(
          tester,
          FileTabs(files: files, shown: files.last),
          width: 700,
        );
        for (var width = 700; width >= 460; width -= step) {
          tester.view.physicalSize = Size(width.toDouble(), 200);
          await tester.pump();
          expect(
            tabOf(tester, files.last).right - tester.getRect(strip).right,
            lessThanOrEqualTo(step + 0.5),
            reason: 'at $width by $step: a frame behind at the most',
          );
        }
        await tester.pumpAndSettle();
        expectInSight(tester, files.last);
      }
    });

    // Its finding 3: an epic is «#1» till its tracker is read.
    testWidgets('the one shown stays in sight as the tracker names the '
        'epics', (tester) async {
      final book = await trackerOf(tester, [
        for (final number in [1, 2, 3]) _epic(number),
      ], unread: true);
      final tabs = FileTabs(
        files: [task(1), task(2), task(3), ...files.take(8)],
        shown: files[7],
      );
      await show(tester, tabs, width: 700, tracker: book);
      expectInSight(tester, files[7]);
      final before = tabOf(tester, task(1)).width;
      await tester.runAsync(() async {
        await book.watch(_project);
        await pumpEventQueue();
      });
      await tester.pumpAndSettle();
      expect(tabOf(tester, task(1)).width, greaterThan(before));
      expectInSight(tester, files[7]);
    });

    testWidgets('one the owner scrolled away stays away as the tracker '
        'names the epics', (tester) async {
      final book = await trackerOf(tester, [
        for (final number in [1, 2, 3]) _epic(number),
      ], unread: true);
      final tabs = FileTabs(
        files: [task(1), task(2), task(3), ...files.take(8)],
        shown: files[7],
      );
      await show(tester, tabs, width: 700, tracker: book);
      scrollOf(tester).jumpTo(0);
      await tester.pump();
      await tester.runAsync(() async {
        await book.watch(_project);
        await pumpEventQueue();
      });
      await tester.pumpAndSettle();
      expect(scrollOf(tester).pixels, 0);
    });

    testWidgets('one the owner scrolled away stays away as the strip narrows', (
      tester,
    ) async {
      final tabs = FileTabs(files: files, shown: files.last);
      await show(tester, tabs, width: 700);
      scrollOf(tester).jumpTo(0);
      await tester.pump();
      await show(tester, tabs);
      expect(scrollOf(tester).pixels, 0);
    });

    testWidgets('another closed does not turn the strip', (tester) async {
      await show(tester, FileTabs(files: files, shown: files[3]), width: 700);
      // The one before the tab shown is cut by the edge; it goes, and the
      // tab shown with it past the edge.
      final scroll = scrollOf(tester);
      scroll.jumpTo(
        scroll.pixels +
            tabOf(tester, files[2]).center.dx -
            tester.getRect(strip).left,
      );
      await tester.pump();
      expectInSight(tester, files[3]);
      final at = scroll.pixels;
      await show(
        tester,
        FileTabs(files: [...files]..removeAt(2), shown: files[3]),
        width: 700,
      );
      expect(scrollOf(tester).pixels, at);
    });

    testWidgets('a name is cut only where its tab is wider than the strip, '
        'its beginning and its close in sight', (tester) async {
      RenderParagraph name(String path) => tester.renderObject(
        find.text(path.split('/').last, skipOffstage: false),
      );
      final probe = named([4, 60, 4]);
      await show(tester, FileTabs(files: probe, shown: probe[0]), width: 900);
      // A bar as wide as leaves the strip the first tab's width and a point.
      final spare = 900 - tester.getRect(strip).left;
      final rest = 900 - spare;
      final looks = 900 - tester.getRect(find.text('Text')).left + 12 + 4;
      final width = rest + tabOf(tester, probe[0]).width + 1 + looks;
      final asks = ValueNotifier(0);
      addTearDown(asks.dispose);
      await show(
        tester,
        FileTabs(files: probe, shown: probe[0]),
        width: width,
        reveals: asks,
      );
      expect(name(probe[0]).didExceedMaxLines, isFalse);
      expectInSight(tester, probe[0]);

      await show(
        tester,
        FileTabs(files: probe, shown: probe[1]),
        width: width,
        reveals: asks,
      );
      expect(name(probe[1]).didExceedMaxLines, isTrue);
      expectInSight(tester, probe[1]);
      final at = scrollOf(tester).pixels;
      asks.value++;
      await tester.pumpAndSettle();
      expect(scrollOf(tester).pixels, at, reason: 'asked again');
    });

    /// The mouse on the middle of [path]'s tab, carried by [by] and held.
    Future<TestGesture> take(
      WidgetTester tester,
      String path,
      double by,
    ) async {
      final mouse = await tester.startGesture(
        tabOf(tester, path).center,
        kind: PointerDeviceKind.mouse,
      );
      for (var step = 0; step < 10; step++) {
        await mouse.moveBy(Offset(by / 10, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      return mouse;
    }

    testWidgets('one carried to the edge turns the strip, which stops as it '
        'is let go, at the place it is let go', (tester) async {
      await show(tester, FileTabs(files: files, shown: files[0]), width: 700);
      final scroll = scrollOf(tester);
      final mouse = await take(
        tester,
        files[1],
        tester.getRect(strip).right - tabOf(tester, files[1]).center.dx,
      );
      for (var frame = 0; frame < 40; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(scroll.pixels, greaterThan(100));
      final at = scroll.pixels;
      // What stands under the tab as it is let go.
      final edge = at + tester.getRect(strip).width;
      final width = tabOf(tester, files[5]).width;
      await mouse.up();
      await tester.pumpAndSettle();
      expect(scroll.pixels, closeTo(at, 20), reason: 'the strip stopped');
      final (path, to) = moved.single;
      expect(path, files[1]);
      expect(to, closeTo(edge / width - 1, 1.1));
    });

    testWidgets('a carry cut short, a tab gone meanwhile, leaves the strip '
        'bringing the tab shown into sight', (tester) async {
      await show(tester, FileTabs(files: files, shown: files[0]), width: 700);
      final mouse = await take(tester, files[1], 40);
      final left = [...files]..removeAt(3);
      await show(tester, FileTabs(files: left, shown: files[0]), width: 700);
      await mouse.up();
      await tester.pumpAndSettle();
      await show(tester, FileTabs(files: left, shown: files.last), width: 700);
      expectInSight(tester, files.last);
    });

    // The review of task 577, finding 2: a session took task 4 meanwhile,
    // and the tab before the one carried was the one that moved.
    testWidgets('one carried is the one that moves, though the items held '
        'change meanwhile', (tester) async {
      final book = await trackerOf(tester, [
        for (final number in [1, 2, 3, 4]) _item(number),
      ]);
      final free = FileTabs(
        files: [
          for (final number in [1, 2, 3, 4]) task(number),
        ],
      );
      final taken = FileTabs(
        files: [
          for (final number in [4, 1, 2, 3]) task(number),
        ],
        held: [task(4)],
      );
      for (final letGoFirst in [true, false]) {
        await show(tester, free, width: 1000, tracker: book);
        final mouse = await take(
          tester,
          task(2),
          tabOf(tester, task(3)).right - tabOf(tester, task(2)).center.dx,
        );
        if (letGoFirst) await mouse.up();
        await show(tester, taken, width: 1000, tracker: book);
        if (!letGoFirst) await mouse.up();
        await tester.pumpAndSettle();
        expect(
          moved.map((move) => move.$1),
          everyElement(task(2)),
          reason: 'let go first: $letGoFirst',
        );
        if (letGoFirst) expect(moved, [(task(2), 3)]);
      }
    });

    testWidgets('a file let go among the items goes first of the files, an '
        'item among the files last of the items', (tester) async {
      final book = await trackerOf(tester, [
        for (final number in [1, 2]) _item(number),
      ]);
      final tabs = FileTabs(
        files: [task(1), task(2), ...files.take(3)],
        shown: files[0],
      );
      await show(tester, tabs, width: 1000, tracker: book);
      var mouse = await take(
        tester,
        files[2],
        tabOf(tester, task(1)).left - tabOf(tester, files[2]).center.dx,
      );
      await mouse.up();
      await tester.pumpAndSettle();
      expect(moved, [(files[2], 2)]);

      await show(tester, tabs, width: 1000, tracker: book);
      mouse = await take(
        tester,
        task(1),
        tabOf(tester, files[2]).right - tabOf(tester, task(1)).center.dx,
      );
      await mouse.up();
      await tester.pumpAndSettle();
      expect(moved, [(task(1), 1)]);
    });
  });

  testWidgets('a tab let go where it stood moves nothing', (tester) async {
    await show(
      tester,
      FileTabs(files: files.take(3).toList(), shown: files[0]),
      width: 1200,
    );
    await carry(tester, 'file-1.md', 6);
    expect(moved, isEmpty);
  });
}

/// What [FileTabsBar.onConversation] tells the presses as: no file's path.
const _conversation = '<conversation>';

const _project = '/Users/owner/work';

/// A task of [_project] as the helper lists it.
Map<String, Object?> _item(
  int number, {
  String status = 'open',
  String? stage,
}) => {
  'number': number,
  'folder': '$number-task',
  'is_epic': false,
  'epic': null,
  'title': 'Task $number',
  'status': status,
  'order': number * 1024,
  'created': '2026-11-19 10:00',
  'closed': null,
  'entries': 0,
  'images': 0,
  'header_broken': false,
  'duplicate': false,
  'stage': ?stage,
  if (stage != null) 'entered': [stage],
};

/// An epic of [_project] as the helper lists it.
Map<String, Object?> _epic(int number) => {
  ..._item(number),
  'is_epic': true,
  'status': null,
  'title': 'Epic $number',
};

/// A release of [_project] as the helper lists it.
Map<String, Object?> _release(int number) => {
  ..._item(number),
  'is_release': true,
  'status': null,
  'title': 'Release $number',
};

/// The stages of [_project]'s tasks.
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
    ],
  },
};

/// The window's colours of the tabs, starting from [start], keeping what
/// the menus choose; none to choose with no [start].
class _Chosen extends StatefulWidget {
  const _Chosen({required this.start, this.blocks, required this.child});

  final Map<DrawerKind, DrawerColour>? start;

  /// The blocks' colours the window has chosen; no scope with none.
  final Map<CompactBlockKind, DrawerColour>? blocks;
  final Widget child;

  @override
  State<_Chosen> createState() => _ChosenState();
}

class _ChosenState extends State<_Chosen> {
  late var _chosen = widget.start;

  @override
  void didUpdateWidget(_Chosen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.start != oldWidget.start) _chosen = widget.start;
  }

  @override
  Widget build(BuildContext context) {
    final child = switch (widget.blocks) {
      final blocks? => BlockColoursScope(
        chosen: blocks,
        onChoose: (_, _) {},
        session: null,
        child: widget.child,
      ),
      null => widget.child,
    };
    return switch (_chosen) {
      final chosen? => DrawerColoursScope(
        chosen: chosen,
        onChoose: (kind, colour) => setState(() {
          _chosen = {
            for (final MapEntry(:key, :value) in chosen.entries)
              if (key != kind) key: value,
            kind: ?colour,
          };
        }),
        child: child,
      ),
      null => child,
    };
  }
}
