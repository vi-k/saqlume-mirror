import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_palette.dart';
import 'package:saqlume/console/drawer_colour.dart';
import 'package:saqlume/console/drawer_line.dart';
import 'package:saqlume/console/drawer_menu.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/section_colours.dart'
    show SectionHue, SectionPaint;
import 'package:saqlume/panel/compact_block.dart';
import 'package:saqlume/panel/palette_strip.dart';
import 'package:saqlume/tracker/tracker_book.dart';
import 'package:saqlume/tracker/tracker_card.dart' show TrackerTaskCard;
import 'package:saqlume/tracker/tracker_model.dart' show trackerNewTabPath;
import 'package:saqlume/window/file_tabs_bar.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/fake_helper.dart';
import '../support/hand_ticker.dart';
import '../support/snapshot_fixtures.dart';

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
    bool item = false,
    List<String> epicTasks = const [],
    Map<DrawerKind, DrawerColour>? chosen,
  }) async {
    moved.clear();
    pressed.clear();
    closed.clear();
    tester.view
      ..physicalSize = Size(width, 200)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: Align(
            alignment: Alignment.topLeft,
            child: _Chosen(
              start: chosen,
              child: FileTabsBar(
                tabs: tabs,
                page: page,
                item: item,
                epicTasks: epicTasks,
                tracker: tracker,
                fleeting: fleeting,
                onShow: pressed.add,
                onMove: (path, to) => moved.add((path, to)),
                onClose: closed.add,
                onEdit: (_) {},
                onReveal: (_) {},
                home: home,
                onLook: (_) {},
                conversation: conversation,
                conversationShown: conversationShown,
                onConversation: () => pressed.add(_conversation),
                conversationMenu: conversationMenu,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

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

  /// Whether the whole of [finder] stands on the bar between the console's
  /// tab and the look's switch.
  bool between(WidgetTester tester, Finder finder) {
    final rect = tester.getRect(finder);
    final left = tester.getRect(find.text('Console')).right;
    final right = tester.getRect(find.text('Text')).left;
    return rect.left >= left && rect.right <= right;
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

  /// A tracker of [_project] listing [items] in [_workflow], read.
  Future<TrackerBook> trackerOf(
    WidgetTester tester,
    List<Map<String, Object?>> items,
  ) async {
    final helper = FakeHelper()
      ..reply('tracker_list', {
        'project': _project,
        'exists': true,
        'revision': 1,
        'workflow': _workflow,
        'items': items,
        'aliases': <String, Object?>{},
        'notes': null,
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
      await book.watch(_project);
      await pumpEventQueue();
    });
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

  // «в табе при открытии задачи надо как-то разумно сокращать выводимый
  // текст» (the owner, 2026-11-28): a task's `#N Title` cut with «…» at 240
  // points, whole in its tooltip; a file's name stands whole.
  testWidgets("a task's tab is cut at 240 points, a file's is not", (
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

    final label = find.text('#13', skipOffstage: false);
    final text = tester.widget<Text>(label);
    expect(text.overflow, TextOverflow.ellipsis);
    expect(text.maxLines, 1);
    final boxes = tester.widgetList<ConstrainedBox>(
      find.ancestor(
        of: label,
        matching: find.byType(ConstrainedBox, skipOffstage: false),
      ),
    );
    expect([for (final box in boxes) box.constraints.maxWidth], contains(240));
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

  // «табы вкладок всегда должны быть видны. при необходимости - обрезать
  // текст. перемотка не нужна»; «на файлы места остаётся мало, поэтому
  // предлагаю при нехватке места объединять их отдельной вкладкой файлы,
  // при наведении на которую показывать список файлов» (the owner's task
  // 74, 2026-12-03).
  testWidgets('files with no room stand as one tab naming the one shown, '
      'nothing scrolls, and the pointer on it lists them', (tester) async {
    await show(tester, FileTabs(files: files, shown: files[19]));
    final group = find.byKey(const ValueKey('file-tabs-files'));
    expect(group, findsOneWidget);
    expect(find.text('Files 20: '), findsOneWidget);
    expect(find.text('file-19.md'), findsOneWidget);
    expect(between(tester, group), isTrue);
    expect(
      find.descendant(of: bar, matching: find.byType(Scrollable)),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('file-tabs-list')), findsNothing);

    final mouse = await hover(tester, group);
    final list = find.byKey(const ValueKey('file-tabs-list'));
    expect(list, findsOneWidget);
    for (final path in files) {
      expect(find.byKey(ValueKey('file-tabs-list-$path')), findsOneWidget);
    }
    expect(
      tester.getRect(list).top,
      tester.getRect(group).bottom,
      reason: 'under the tab',
    );
    // From the tab to the list it stays; off both it goes.
    await mouse.moveTo(
      tester.getCenter(find.byKey(ValueKey('file-tabs-list-${files[0]}'))),
    );
    await tester.pump(Duration.zero);
    expect(list, findsOneWidget);
    await mouse.moveTo(Offset(tester.getRect(bar).right - 2, 190));
    await tester.pump(Duration.zero);
    expect(list, findsNothing);
  });

  testWidgets(
    "a row of a group's list shows its tab, and its close closes it",
    (tester) async {
      await show(tester, FileTabs(files: files, shown: files[0]));
      await hover(tester, find.byKey(const ValueKey('file-tabs-files')));
      final row = find.byKey(ValueKey('file-tabs-list-${files[3]}'));
      await tester.tap(
        find.descendant(of: row, matching: find.byType(BlockAction)),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      expect(closed, [files[3]]);
      expect(pressed, isEmpty);
      expect(find.byKey(const ValueKey('file-tabs-list')), findsOneWidget);

      await tester.tap(row, kind: PointerDeviceKind.mouse);
      await tester.pump();
      expect(pressed, [files[3]]);
      expect(find.byKey(const ValueKey('file-tabs-list')), findsNothing);
    },
  );

  // «Мимолётная вкладка остаётся курсивом и в списке» (the design of task
  // 74).
  testWidgets("a fleeting tab stays slanted in its group's list", (
    tester,
  ) async {
    await show(
      tester,
      FileTabs(files: files, shown: files[5]),
      fleeting: {files[5]},
    );
    await hover(tester, find.byKey(const ValueKey('file-tabs-files')));
    final name = find.descendant(
      of: find.byKey(ValueKey('file-tabs-list-${files[5]}')),
      matching: find.text('file-5.md'),
    );
    expect(tester.widget<Text>(name).style?.fontStyle, FontStyle.italic);
    expect(
      tester
          .widget<Text>(
            find.descendant(
              of: find.byKey(ValueKey('file-tabs-list-${files[6]}')),
              matching: find.text('file-6.md'),
            ),
          )
          .style
          ?.fontStyle,
      isNot(FontStyle.italic),
    );
  });

  testWidgets('past the groups the names are cut with «…», every tab on the '
      'bar', (tester) async {
    String long(String name) => '/Users/owner/work/${name * 12}.md';
    final both = [long('alpha-'), long('omega-')];
    await show(tester, FileTabs(files: both, shown: both[0]), width: 600);
    expect(tester.takeException(), isNull);
    final group = find.byKey(const ValueKey('file-tabs-files'));
    expect(group, findsOneWidget);
    expect(between(tester, group), isTrue);
    final name = find.descendant(
      of: group,
      matching: find.text(both[0].split('/').last),
    );
    expect(tester.widget<Text>(name).overflow, TextOverflow.ellipsis);
    expect(
      tester.renderObject<RenderParagraph>(name).didExceedMaxLines,
      isTrue,
      reason: 'cut, not whole',
    );
    expect(
      tester.getRect(name).right,
      lessThanOrEqualTo(tester.getRect(group).right),
      reason: 'within its tab',
    );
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

    // An item's page: its tab the sky of a task held, no black, and its
    // line under the tabs. «цвет табов задач и эпиков везде сделай
    // небесным. никакого чёрного» (the owner, task 125).
    await show(tester, const FileTabs(files: []), page: '#10 Payments');
    final skyOff = fill(page);
    await show(
      tester,
      const FileTabs(files: []),
      page: '#10 Payments',
      item: true,
    );
    final sky = drawerLineColours(
      Theme.of(tester.element(page)).brightness,
      trackerTaskPaint,
    );
    expect(fill(page), isNot(skyOff));
    expect(fill(page), Color.alphaBlend(sky.fill, ground));
    expect(lineColour(), sky.line);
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
      tester.getRect(find.byKey(const ValueKey('file-tabs-files'))).left,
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

  group('tasks held', () {
    // Task 62 of the tracker: «показывать её вкладкой на ряду с консолью,
    // сразу справа от неё. без крестика, т.е. без возможности закрыть».
    String task(int number) => 'tracker:/Users/owner/work#$number';

    testWidgets('a task held stands right of the console with no cross, in '
        "a task's sky, room after it", (tester) async {
      await show(
        tester,
        FileTabs(
          files: [task(13), files[0], files[1]],
          shown: files[0],
          held: [task(13)],
        ),
        width: 1200,
      );
      final held = tester.getRect(find.text('Task'));
      expect(
        held.left,
        greaterThan(tester.getRect(find.text('Console')).right),
      );
      expect(
        find.descendant(
          of: find.ancestor(
            of: find.text('Task'),
            matching: find.byType(InkWell),
          ),
          matching: find.byType(BlockAction),
        ),
        findsNothing,
      );
      expect(find.byType(BlockAction), findsNWidgets(2), reason: 'the files');
      // «табы вкладок задач сделать небесного цвета» (task 115): not shown,
      // no fill and its words muted on the bar's ground; a file's tab wears
      // none.
      expect(fillOf(tester, 'Task'), isNull);
      expect(wordsOf(tester, 'Task'), muted(tester, trackerTaskPaint));
      expect(fillOf(tester, 'file-1.md'), isNull);
      final apart = tester.getRect(
        find.byKey(const ValueKey('file-tabs-apart')),
      );
      expect(apart.left, greaterThanOrEqualTo(held.right));
      expect(
        tester.getRect(find.text('file-0.md')).left,
        greaterThanOrEqualTo(apart.right),
      );
      await tester.tap(find.text('Task'), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(pressed, [task(13)]);
    });

    testWidgets('a task held is not carried, and a file carried left of the '
        'files goes after the tasks', (tester) async {
      await show(
        tester,
        FileTabs(
          files: [task(13), files[0], files[1]],
          shown: files[0],
          held: [task(13)],
        ),
        width: 1200,
      );
      final width = tester.getRect(find.byKey(ValueKey(files[0]))).width;
      await carry(tester, 'Task', width * 2);
      expect(moved, isEmpty);
      await carry(tester, 'file-1.md', -width * 4);
      expect(moved, [(files[1], 1)]);
      expect(
        tester.getRect(find.text('Task')).right,
        lessThanOrEqualTo(tester.getRect(find.text('file-0.md')).left),
      );
    });

    testWidgets('a task open as a tab like any goes among those held and '
        'back, shown all along', (tester) async {
      await show(
        tester,
        FileTabs(files: [files[0], task(13)], shown: task(13)),
        width: 1200,
      );
      expect(find.byType(BlockAction), findsNWidgets(2));
      await show(
        tester,
        FileTabs(
          files: [task(13), files[0]],
          shown: task(13),
          held: [task(13)],
        ),
        width: 1200,
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Task'), findsOneWidget);
      expect(find.byType(BlockAction), findsOneWidget);
      await show(
        tester,
        FileTabs(files: [task(13), files[0]], shown: task(13)),
        width: 1200,
      );
      expect(tester.takeException(), isNull);
      expect(find.byType(BlockAction), findsNWidgets(2));
      expect(find.byKey(const ValueKey('file-tabs-held-line')), findsNothing);
    });

    // «задачи, которые выполняет сессия, показывать после Беседы ... на
    // вкладках задач показывать этап» (the owner's task 74, 2026-12-03),
    // and then «прикрепленную вкладку с задачей переименуй в "Задача" и
    // больше ничего. прочие вкладки с задачами остаются как есть», «тултип
    // не надо. если две задачи, то "Задача #99" без названия» (task 115,
    // 2026-12-05).
    testWidgets('a task held stands as Task and nothing else, two as Task '
        'with their numbers, with no tip', (tester) async {
      final book = await trackerOf(tester, [
        _item(13, status: 'working', stage: 'build'),
        _item(14, status: 'working'),
        _item(15, status: 'done'),
      ]);
      Finder tips(Finder words) =>
          find.ancestor(of: words, matching: find.byType(Tooltip));
      await show(
        tester,
        FileTabs(
          files: [task(13), task(15), files[0]],
          shown: files[0],
          held: [task(13)],
        ),
        width: 1200,
        tracker: book,
      );
      expect(find.text('Task'), findsOneWidget);
      expect(find.text('#13 Task 13'), findsNothing);
      expect(find.text(' · Build'), findsNothing);
      expect(tips(find.text('Task')), findsNothing);

      await show(
        tester,
        FileTabs(
          files: [task(13), task(14), task(15), files[0]],
          shown: files[0],
          held: [task(13), task(14)],
        ),
        width: 1200,
        tracker: book,
      );
      expect(find.text('Task'), findsNothing);
      expect(find.text('Task #13'), findsOneWidget);
      expect(find.text('Task #14'), findsOneWidget);
      expect(find.text('#13 Task 13'), findsNothing);
      expect(tips(find.text('Task #13')), findsNothing);
      expect(tips(find.text('Task #14')), findsNothing);
      // A task not held keeps its number and title, and its tip.
      expect(find.text('#15 Task 15'), findsOneWidget);
      expect(tips(find.text('#15 Task 15')), findsOneWidget);
    });

    // «на табе эпика написать Эпик (без номера)» (the owner, task 134): an
    // epic held stands as Epic, with no tip, as a task held as Task. It wore
    // its name till then (codex review of task 115, finding 11).
    testWidgets('an epic held stands as Epic beside a task held as Task', (
      tester,
    ) async {
      final book = await trackerOf(tester, [
        _item(13, status: 'working'),
        _epic(14),
      ]);
      Finder tips(Finder words) =>
          find.ancestor(of: words, matching: find.byType(Tooltip));
      await show(
        tester,
        FileTabs(
          files: [task(13), task(14), files[0]],
          shown: files[0],
          held: [task(13), task(14)],
        ),
        width: 1200,
        tracker: book,
      );
      expect(find.text('Epic'), findsOneWidget);
      expect(find.text('#14 Epic 14'), findsNothing);
      expect(tips(find.text('Epic')), findsNothing);
      expect(find.text('Task'), findsOneWidget);
      expect(find.text('Task #13'), findsNothing);
      // The epic first, after History's place.
      expect(
        tester.getRect(find.text('Task')).left,
        greaterThanOrEqualTo(tester.getRect(find.text('Epic')).right),
      );
      expect(wordsOf(tester, 'Epic'), muted(tester, trackerTaskPaint));
    });

    // «при работе эпика вкладка эпика встаёт отдельной от других задач
    // вкладкой ... с другими задачами она не объединяется. на табе эпика
    // написать Эпик (без номера). задачи эпика идут отдельной
    // вкладкой-группой» (the owner, task 134).
    testWidgets("beside its lead's console an epic stands apart as Epic, its "
        'tasks one pinned group after it', (tester) async {
      final book = await trackerOf(tester, [
        _epic(20),
        {..._item(21, status: 'working', stage: 'build'), 'epic': 20},
        {..._item(22, status: 'working', stage: 'build'), 'epic': 20},
        {..._item(23), 'epic': 20},
      ]);
      final epicTasks = [task(21), task(22), task(23)];
      final tabs = FileTabs(
        files: [task(20), task(21), task(22), files[0]],
        shown: files[0],
        held: [task(20), task(21), task(22)],
      );
      for (final width in [1600.0, 300.0]) {
        await show(
          tester,
          tabs,
          width: width,
          tracker: book,
          epicTasks: epicTasks,
        );
        final epic = find.text('Epic');
        final group = find.byKey(const ValueKey('file-tabs-epicTasks'));
        expect(epic, findsOneWidget, reason: 'at $width');
        expect(group, findsOneWidget, reason: 'one group at $width');
        expect(
          find.descendant(of: group, matching: epic),
          findsNothing,
          reason: 'the epic not in a group at $width',
        );
        expect(
          find.byKey(const ValueKey('file-tabs-tasks')),
          findsNothing,
          reason: "the epic's tasks held not again among those held",
        );
        expect(find.text('Task'), findsNothing);
        expect(find.text('Tasks 3'), findsOneWidget);
        // The epic, its group right after it, then the room before the
        // tabs with a close.
        expect(
          tester.getRect(group).left,
          greaterThanOrEqualTo(tester.getRect(epic).right),
        );
        expect(
          tester.getRect(find.byKey(const ValueKey('file-tabs-apart'))).left,
          greaterThanOrEqualTo(tester.getRect(group).right),
        );
      }

      await show(
        tester,
        tabs,
        width: 1600,
        tracker: book,
        epicTasks: epicTasks,
      );
      expect(find.text('file-0.md'), findsOneWidget);
      expect(wordsOf(tester, 'Tasks 3'), muted(tester, trackerTaskClosedPaint));
      await hover(tester, find.byKey(const ValueKey('file-tabs-epicTasks')));
      for (final path in epicTasks) {
        final row = find.byKey(ValueKey('file-tabs-list-$path'));
        expect(row, findsOneWidget);
        expect(
          find.descendant(of: row, matching: find.byType(BlockAction)),
          findsNothing,
          reason: 'no close',
        );
        expect(
          find.descendant(of: row, matching: find.text('Build')),
          path == task(23) ? findsNothing : findsOneWidget,
          reason: 'the stage of those the session holds',
        );
      }
    });

    // A task the lead holds of no epic of its stands after the epic's
    // group, as Task (task 134).
    testWidgets("a task the lead holds of no epic stands after the epic's "
        'group', (tester) async {
      final book = await trackerOf(tester, [
        _epic(20),
        {..._item(21, status: 'working', stage: 'build'), 'epic': 20},
        _item(30, status: 'working', stage: 'build'),
      ]);
      await show(
        tester,
        FileTabs(
          files: [task(20), task(21), task(30)],
          shown: task(30),
          held: [task(20), task(21), task(30)],
        ),
        width: 1600,
        tracker: book,
        epicTasks: [task(21)],
      );
      final group = find.byKey(const ValueKey('file-tabs-epicTasks'));
      expect(find.text('Tasks 1'), findsOneWidget);
      expect(find.text('Task'), findsOneWidget, reason: 'the one held apart');
      expect(
        tester.getRect(find.text('Task')).left,
        greaterThanOrEqualTo(tester.getRect(group).right),
      );
      expect(
        tester.getRect(group).left,
        greaterThanOrEqualTo(tester.getRect(find.text('Epic')).right),
      );
    });

    // The review of task 134: a task of the epic the lead holds, shown,
    // draws the line of the group it stands in, the muted sky, and a task's
    // draft stands among the files, not as a second «Tasks».
    testWidgets("beside its lead's console a task of the epic shown draws "
        "its group's muted line, a draft stands among the files", (
      tester,
    ) async {
      final book = await trackerOf(tester, [
        _epic(20),
        {..._item(21, status: 'working', stage: 'build'), 'epic': 20},
        {..._item(22), 'epic': 20},
        _item(30, status: 'working', stage: 'build'),
        _item(31),
      ]);
      final draft = trackerNewTabPath('/Users/owner/work', 'd1');
      FileTabs tabs(String shown) => FileTabs(
        files: [
          task(20),
          task(21),
          task(30),
          draft,
          task(31),
          files[0],
          files[1],
        ],
        shown: shown,
        held: [task(20), task(21), task(30)],
      );
      Color line() => tester
          .widget<ColoredBox>(
            find.descendant(
              of: find.byKey(const ValueKey('file-tabs-line')),
              matching: find.byType(ColoredBox),
            ),
          )
          .color;
      Color lineOf({required bool held}) {
        final context = tester.element(find.byType(FileTabsBar));
        return drawerLineColours(
          Theme.of(context).brightness,
          trackerTaskTabPaint(context, held: held),
        ).line;
      }

      Future<void> showing(String shown, {double width = 1600}) => show(
        tester,
        tabs(shown),
        width: width,
        tracker: book,
        epicTasks: [task(21), task(22)],
      );
      await showing(task(21));
      expect(lineOf(held: false), isNot(lineOf(held: true)));
      expect(line(), lineOf(held: false), reason: "the epic's group's");
      await showing(task(30));
      expect(line(), lineOf(held: true), reason: 'a task held apart');

      expect(find.byKey(const ValueKey('file-tabs-pages')), findsNothing);
      final strip = find.byKey(const ValueKey('file-tabs-files-strip'));
      expect(
        find.descendant(of: strip, matching: find.byType(Text)),
        findsNWidgets(4),
        reason: 'the draft, the task of no epic and the two files',
      );
      // Short of room they go into one tab together.
      await showing(files[0], width: 560);
      expect(find.byKey(const ValueKey('file-tabs-pages')), findsNothing);
      expect(find.byKey(const ValueKey('file-tabs-files')), findsOneWidget);
    });

    // «если задач три и больше (или они не помещаются), тоже объединять в
    // одну вкладку».
    testWidgets('three tasks held stand as one tab, room or not, listed with '
        'their stages and no close', (tester) async {
      final book = await trackerOf(tester, [
        for (final number in [1, 2, 3])
          _item(number, status: 'working', stage: 'build'),
      ]);
      final held = [task(1), task(2), task(3)];
      await show(
        tester,
        FileTabs(files: [...held, files[0]], shown: task(2), held: held),
        width: 1600,
        tracker: book,
      );
      final group = find.byKey(const ValueKey('file-tabs-tasks'));
      expect(group, findsOneWidget);
      expect(find.text('Tasks 3: '), findsOneWidget);
      expect(
        find.descendant(of: group, matching: find.text('#2 Task 2')),
        findsOneWidget,
      );
      // A tracker task's sky, bright for the task shown in it (task 115).
      expect(fillOf(tester, 'Tasks 3: '), solid(tester, trackerTaskPaint));
      expect(find.text('file-0.md'), findsOneWidget, reason: 'room for it');

      await hover(tester, group);
      for (final path in held) {
        final row = find.byKey(ValueKey('file-tabs-list-$path'));
        expect(
          find.descendant(of: row, matching: find.text('Build')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: row, matching: find.byType(BlockAction)),
          findsNothing,
        );
      }
      await tester.tap(
        find.byKey(ValueKey('file-tabs-list-${task(3)}')),
        kind: PointerDeviceKind.mouse,
      );
      expect(pressed, [task(3)]);
    });

    // «на вкладке-группе задач написано "Файлы". я бы хотел там увидеть
    // "Задачи"», then «файлы гоуппируй отдельной вкладкой, задачи
    // отдельной» (the owner, task 125).
    testWidgets('the pages of tasks group apart from the files, as Tasks', (
      tester,
    ) async {
      final book = await trackerOf(tester, [
        for (var number = 21; number <= 23; number++)
          _item(number, status: 'working', stage: 'build'),
      ]);
      final pages = [
        for (var number = 21; number <= 23; number++) task(number),
      ];
      final tabs = FileTabs(
        files: [pages[0], ...files.take(3), pages[1], pages[2]],
        shown: files[0],
      );
      // Room for all: the pages among the files, as they stand.
      await show(tester, tabs, width: 1600, tracker: book);
      expect(find.byKey(const ValueKey('file-tabs-pages')), findsNothing);
      expect(find.byKey(const ValueKey('file-tabs-files')), findsNothing);
      expect(
        tester.getRect(find.text('file-0.md')).left,
        greaterThanOrEqualTo(tester.getRect(find.text('#21 Task 21')).right),
      );
      expect(
        tester.getRect(find.text('#22 Task 22')).left,
        greaterThanOrEqualTo(tester.getRect(find.text('file-2.md')).right),
      );
      // No room: the files first, then the pages, each a tab of its own.
      await show(tester, tabs, width: 300, tracker: book);
      expect(find.byKey(const ValueKey('file-tabs-pages')), findsOneWidget);
      expect(find.byKey(const ValueKey('file-tabs-files')), findsOneWidget);
      expect(find.text('Tasks 3'), findsOneWidget);
      expect(find.text('Files 3: '), findsOneWidget);
      expect(
        tester.getRect(find.byKey(const ValueKey('file-tabs-files'))).left,
        greaterThanOrEqualTo(
          tester.getRect(find.byKey(const ValueKey('file-tabs-pages'))).right,
        ),
      );
      // A group of pages wears the tasks' muted sky.
      expect(wordsOf(tester, 'Tasks 3'), muted(tester, trackerTaskClosedPaint));
    });

    // «давай на странице эпика всегда будем показывать все его задачи
    // и всегда во вкладке группе. там видно и все задачи, и их кол-во.
    // закрывать их крестиком будет нельзя» (the owner, task 125).
    testWidgets("an epic's page has all its tasks in one group, none with a "
        'close', (tester) async {
      final book = await trackerOf(tester, [
        _item(21, status: 'working', stage: 'build'),
        _item(22),
        _item(23, status: 'done'),
      ]);
      final pages = [
        for (var number = 21; number <= 23; number++) task(number),
      ];
      // One of them open on the page, and a file; room for all.
      await show(
        tester,
        FileTabs(files: [pages[1], files[0]], shown: pages[1]),
        page: 'Epic',
        item: true,
        epicTasks: pages,
        width: 1600,
        tracker: book,
      );
      final group = find.byKey(const ValueKey('file-tabs-pages'));
      expect(group, findsOneWidget, reason: 'grouped with room for all');
      expect(find.text('Tasks 3: '), findsOneWidget);
      expect(
        find.byKey(const ValueKey('file-tabs-done')),
        findsNothing,
        reason: 'the one done among them',
      );
      expect(find.text('file-0.md'), findsOneWidget);

      await hover(tester, group);
      for (final path in pages) {
        final row = find.byKey(ValueKey('file-tabs-list-$path'));
        expect(row, findsOneWidget);
        expect(
          find.descendant(of: row, matching: find.byType(BlockAction)),
          findsNothing,
          reason: 'no close',
        );
      }
      // One not open on the page yet is asked for all the same.
      await tester.tap(
        find.byKey(ValueKey('file-tabs-list-${pages[2]}')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      expect(pressed, [pages[2]]);
    });

    // The review of task 125: on an epic's page its group has its tasks
    // alone; a new task's draft opened there, and a task of no epic, stand
    // among the files with a close, not lost.
    testWidgets("an epic's page keeps a draft and another task among the "
        'files', (tester) async {
      final book = await trackerOf(tester, [_item(21), _item(30)]);
      final draft = trackerNewTabPath('/Users/owner/work', 'd1');
      await show(
        tester,
        FileTabs(files: [draft, task(30), files[0]], shown: draft),
        page: 'Epic',
        item: true,
        epicTasks: [task(21)],
        width: 1600,
        tracker: book,
      );
      expect(find.byKey(const ValueKey('file-tabs-pages')), findsOneWidget);
      expect(find.text('Tasks 1'), findsOneWidget, reason: 'the draft not in');
      expect(find.text('#30 Task 30'), findsOneWidget);
      expect(find.text('file-0.md'), findsOneWidget);
      final strip = find.byKey(const ValueKey('file-tabs-files-strip'));
      expect(
        find.descendant(of: strip, matching: find.text('#30 Task 30')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: strip, matching: find.byType(Text)),
        findsNWidgets(3),
        reason: 'the draft, the task and the file',
      );
    });

    // «после выполнения задача показывается отдельной вкладкой с крестиком
    // (как сейчас) или уходит во вкладку Выполненные, если не вмещается».
    testWidgets('a task done stands after those held with a close, and with '
        'no room goes into Done after the files', (tester) async {
      final book = await trackerOf(tester, [
        _item(13, status: 'working', stage: 'build'),
        _item(14, status: 'done'),
        _item(15, status: 'dropped'),
      ]);
      final tabs = FileTabs(
        files: [task(13), task(14), task(15), ...files.take(3)],
        shown: files[0],
        held: [task(13)],
      );
      await show(tester, tabs, width: 1600, tracker: book);
      final held = tester.getRect(find.text('Task'));
      final done = tester.getRect(find.text('#14 Task 14'));
      // Room between the tasks held and those with a close, none among
      // those with a close (task 115).
      final apart = tester.getRect(
        find.byKey(const ValueKey('file-tabs-apart')),
      );
      expect(apart.left, greaterThanOrEqualTo(held.right));
      expect(done.left, greaterThanOrEqualTo(apart.right));
      expect(find.byKey(const ValueKey('file-tabs-apart')), findsOneWidget);
      expect(
        tester.getRect(find.text('file-0.md')).left,
        greaterThan(tester.getRect(find.text('#15 Task 15')).right),
      );
      expect(
        find.byType(BlockAction),
        findsNWidgets(5),
        reason: 'the two done and the three files',
      );
      // The tasks done in a task's sky too, «все. и выполненные тоже»,
      // muted, as every task's tab with a close: «цвет у табов задач
      // с крестиком сделай приглушённым небесным» (the owner's task 115,
      // 2026-12-05). The task held keeps the sky.
      expect(trackerTaskClosedPaint.hue, SectionHue.mutedSky);
      expect(
        wordsOf(tester, '#14 Task 14'),
        muted(tester, trackerTaskClosedPaint),
      );
      expect(
        wordsOf(tester, '#15 Task 15'),
        muted(tester, trackerTaskClosedPaint),
      );
      expect(wordsOf(tester, 'Task'), muted(tester, trackerTaskPaint));
      // A file shown: the console's ground under the tabs, as no line.
      final brightness = Theme.of(tester.element(bar)).brightness;
      Color line() => tester
          .widget<ColoredBox>(
            find.descendant(
              of: find.byKey(const ValueKey('file-tabs-line')),
              matching: find.byType(ColoredBox),
            ),
          )
          .color;
      expect(line(), consoleTheme(brightness).background);

      await show(tester, tabs, width: 1100, tracker: book);
      expect(find.byKey(const ValueKey('file-tabs-files')), findsOneWidget);
      expect(find.byKey(const ValueKey('file-tabs-done')), findsNothing);
      await show(tester, tabs, width: 900, tracker: book);
      expect(find.byKey(const ValueKey('file-tabs-files')), findsOneWidget);
      expect(find.byKey(const ValueKey('file-tabs-done')), findsOneWidget);
      expect(find.text('Done 2'), findsOneWidget);
      expect(find.text('Task'), findsOneWidget, reason: 'one held');
      // A group of tasks wears their sky, the files' group none; the file
      // shown is among the files.
      expect(fillOf(tester, 'Done 2'), isNull);
      expect(wordsOf(tester, 'Done 2'), muted(tester, trackerTaskClosedPaint));
      expect(
        fillOf(tester, 'Files 3: '),
        consoleTheme(Theme.of(tester.element(bar)).brightness).background,
      );

      // A task done shown: solid muted sky on the console's ground, its
      // line under the tabs; a task held shown, the sky's.
      await show(
        tester,
        FileTabs(files: tabs.files, shown: task(14), held: tabs.held),
        width: 1600,
        tracker: book,
      );
      expect(
        fillOf(tester, '#14 Task 14'),
        solid(tester, trackerTaskClosedPaint),
      );
      expect(
        line(),
        drawerLineColours(brightness, trackerTaskClosedPaint).line,
      );
      await show(
        tester,
        FileTabs(files: tabs.files, shown: task(13), held: tabs.held),
        width: 1600,
        tracker: book,
      );
      expect(line(), drawerLineColours(brightness, trackerTaskPaint).line);
    });

    // «убери показ карточки задачи из Беседы, из Задачи, из таба Задачи»
    // (the owner's task 115, 2026-12-05): every tab keeps its tip but
    // the task held's, «тултип не надо» (the same day).
    testWidgets("resting on a task's tab opens no card, its tip as a file's", (
      tester,
    ) async {
      final book = await trackerOf(tester, [
        _item(13, status: 'working', stage: 'build'),
        _item(14, status: 'done'),
      ]);
      await show(
        tester,
        FileTabs(
          files: [task(13), task(14), task(15), files[0]],
          shown: files[0],
          held: [task(13)],
        ),
        width: 1200,
        tracker: book,
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(1100, 150));
      addTearDown(mouse.removePointer);
      for (final label in ['Task', '#14 Task 14']) {
        await mouse.moveTo(tester.getCenter(find.text(label)));
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.byType(TrackerTaskCard), findsNothing, reason: label);
        await mouse.moveTo(const Offset(1100, 150));
        await tester.pump(const Duration(milliseconds: 300));
      }
      for (final words in [
        find.text('#14 Task 14'),
        find.textContaining('#15'),
        find.text('file-0.md'),
      ]) {
        expect(
          find.ancestor(of: words, matching: find.byType(Tooltip)),
          findsOneWidget,
        );
      }
      expect(
        find.ancestor(of: find.text('Task'), matching: find.byType(Tooltip)),
        findsNothing,
      );
    });

    testWidgets('a file carried among the files keeps the tasks done where '
        'they stand', (tester) async {
      final book = await trackerOf(tester, [
        _item(13, status: 'working'),
        _item(14, status: 'done'),
      ]);
      await show(
        tester,
        FileTabs(
          files: [task(13), files[0], task(14), files[1], files[2]],
          shown: files[0],
          held: [task(13)],
        ),
        width: 1600,
        tracker: book,
      );
      final width = tester.getRect(find.byKey(ValueKey(files[1]))).width;
      await carry(tester, 'file-2.md', -width * 4);
      expect(moved, [(files[2], 1)]);
      moved.clear();
      await carry(tester, 'file-0.md', width);
      expect(moved, [(files[0], 3)]);
      moved.clear();
      await carry(tester, '#14 Task 14', -width * 2);
      expect(moved, isEmpty, reason: 'a task done is not carried');
    });
  });

  // «по правой кнопке на табе дай меню, где можно будет поменять цвет таба.
  // цвет таба влияет на обе разделительные полосы (над шапкой и под
  // шапкой), на цвет табов фильтров» (the owner's task 115, 2026-12-05):
  // one colour a kind for the window, on every tab.
  group("a tab's colour", () {
    String task(int number) => 'tracker:/Users/owner/work#$number';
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

    testWidgets("a task's tab offers the tasks' colour: those held wear it, "
        'those with a close its muted one, and a group of files the muted '
        "one while a task's tab is the one shown in it", (tester) async {
      final book = await trackerOf(tester, [
        _item(13, status: 'working', stage: 'build'),
        _item(14, status: 'done'),
        _item(16, status: 'open'),
      ]);
      await show(
        tester,
        FileTabs(
          files: [task(13), task(14), files[0]],
          shown: task(14),
          held: [task(13)],
        ),
        width: 1200,
        tracker: book,
        chosen: {DrawerKind.taskTab: const DrawerColour.hue(SectionHue.violet)},
      );
      final violet = chosen(SectionHue.violet);
      final mutedViolet = chosen(SectionHue.mutedViolet);
      expect(fillOf(tester, 'Task'), isNull);
      expect(wordsOf(tester, 'Task'), muted(tester, violet));
      expect(fillOf(tester, '#14 Task 14'), solid(tester, mutedViolet));
      expect(
        lineOf(tester),
        drawerLineColours(Brightness.light, mutedViolet).line,
      );

      await rightClick(tester, find.text('Task'));
      final strip = find.byType(PaletteStrip);
      expect(strip, findsOneWidget);
      expect(tester.widget<PaletteStrip>(strip).ringed, SectionHue.violet);
      await tester.tap(find.byKey(const Key('taskTab-colour-teal')));
      await tester.pumpAndSettle();
      expect(strip, findsNothing, reason: 'closed');
      expect(wordsOf(tester, 'Task'), muted(tester, chosen(SectionHue.teal)));

      // Review's finding 2: a task's colour under the files' grey group.
      await show(
        tester,
        FileTabs(files: [task(16), ...files], shown: task(16)),
        tracker: book,
        chosen: const {},
      );
      expect(find.byKey(const ValueKey('file-tabs-files')), findsOneWidget);
      expect(
        fillOf(tester, '#16 Task 16'),
        solid(tester, trackerTaskClosedPaint),
      );
      expect(
        lineOf(tester),
        drawerLineColours(Brightness.light, trackerTaskClosedPaint).line,
      );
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
  const _Chosen({required this.start, required this.child});

  final Map<DrawerKind, DrawerColour>? start;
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
  Widget build(BuildContext context) => switch (_chosen) {
    final chosen? => DrawerColoursScope(
      chosen: chosen,
      onChoose: (kind, colour) => setState(() {
        _chosen = {
          for (final MapEntry(:key, :value) in chosen.entries)
            if (key != kind) key: value,
          kind: ?colour,
        };
      }),
      child: widget.child,
    ),
    null => widget.child,
  };
}
