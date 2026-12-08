import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/console/conversation_view.dart';
import 'package:saqlume/console/drawer_colour.dart';
import 'package:saqlume/console/drawer_line.dart';
import 'package:saqlume/console/drawer_menu.dart';
import 'package:saqlume/console/history_slot.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/conversation.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart';
import 'package:saqlume/panel/blocks/section_colours.dart';
import 'package:saqlume/panel/blocks/session_sections.dart';
import 'package:saqlume/panel/palette_strip.dart';
import 'package:saqlume/window/history_drawer.dart';
import 'package:saqlume/window/window_layout.dart';

import '../support/snapshot_fixtures.dart';

/// TODO.md, the owner's, 2026-11-13: «добавь контекстное меню для ручек.
/// там выбор цвета из палитры. для терминала - по умолчанию берёт цвет
/// терминалов. у сводки и истории можно также выбрать цвет сессии».
void main() {
  final links = ConsoleLinks(
    opener: _Opener(),
    home: '/tmp',
    hostNames: const {},
    note: (_) {},
    beep: () {},
  );
  final session = AgentSession.fromJson({
    ...agentSessionJson(state: 'idleInferred'),
    'conversation': {'key': 'claude:abc', 'length': 1},
  });
  // History's menu on its filters, and on its tab over the centre
  // (centre_test.dart): its handle on the terminal's strip had it till
  // «убери Беседу из Консоли» (the owner, 2026-12-04).
  final filters = find.byKey(const Key('history-filters'));
  final placed = <HistoryDrawerPlace>[];
  final kept = <bool>[];
  const sessionSection = SectionPaint(
    hue: SectionHue.violet,
    step: 0,
    byOwner: true,
  );
  // The terminal's strip's default, the Agents block's section of
  // terminals'.
  const terminals = SectionPaint(
    hue: SectionHue.green,
    step: 0,
    byOwner: false,
  );

  /// History on its tab, its filters under it, under a scope of the
  /// drawers' colours that starts from [chosen] and keeps what the menu
  /// chooses.
  Future<Map<DrawerKind, DrawerColour>> show(
    WidgetTester tester, {
    Map<DrawerKind, DrawerColour> chosen = const {},
    bool scope = true,
    bool? keepsOnDisk,
    bool follows = false,
    HistoryDrawerPlace place = const HistoryDrawerPlace(full: true),
  }) async {
    kept.clear();
    tester.view
      ..physicalSize = const Size(800, 600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final sections = SessionSections()
      ..take({session.id: (paint: sessionSection, depth: 0)});
    addTearDown(sections.dispose);
    var current = chosen;
    // Where the drawer asked to be, given back as the window gives it when
    // it [follows]: open, History shows its intro over the window.
    var where = place;
    Widget drawer(StateSetter setState) => HistoryDrawer(
      session: session,
      place: where,
      onPlace: (place) {
        placed.add(place);
        if (follows) setState(() => where = place);
      },
      keepsOnDisk: keepsOnDisk,
      onKeep: kept.add,
      read: (_) async => const <ConversationEntry>[],
      links: links,
      child: Builder(
        builder: (context) => Column(
          children: [
            const Expanded(child: HistoryUnder(child: SizedBox.expand())),
            ?HistorySlot.maybeOf(context)!
                .filters(ground: const Color(0xFF000000)),
          ],
        ),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: SessionSectionsScope(
            notifier: sections,
            child: StatefulBuilder(
              builder: (context, setState) => scope
                  ? DrawerColoursScope(
                      chosen: current,
                      onChoose: (kind, colour) => setState(() {
                        current = {
                          for (final MapEntry(:key, :value) in current.entries)
                            if (key != kind) key: value,
                          kind: ?colour,
                        };
                      }),
                      child: drawer(setState),
                    )
                  : drawer(setState),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return current;
  }

  /// History's own colour, the edge of its page.
  Color line(WidgetTester tester) =>
      tester.widget<ConversationView>(find.byType(ConversationView)).edge!;

  /// History's colour when the owner chose none.
  final orange = drawerLineColours(Brightness.light, historyPaint).line;

  Future<void> rightClick(WidgetTester tester, Finder at) async {
    placed.clear();
    final mouse = await tester.startGesture(
      tester.getCenter(at),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pump(const Duration(milliseconds: 80));
    await mouse.up();
    await tester.pumpAndSettle();
    // The menu, and nothing else: «правая кнопка на Истории и Терминале
    // показывает меню и открывает бокс. не надо открывать» (the owner,
    // 2026-11-13).
    expect(placed, isEmpty, reason: 'History stays as it was');
  }

  // «закрепи цвета Беседы и Задач и убери настройки из меню» (the
  // owner's task 74, 2026-12-04): History's menu chose the colours of its
  // line and of its tasks, the session's among them, till then. Its tab's
  // colour came back at its foot with «по правой кнопке на табе дай меню,
  // где можно будет поменять цвет таба. цвет таба влияет на обе
  // разделительные полосы (над шапкой и под шапкой), на цвет табов
  // фильтров» (task 115, 2026-12-05): one strip, its tasks' none.
  testWidgets('the right button on the filters opens History\'s menu, its '
      "tab's colour at its foot, which its line and filters wear", (
    tester,
  ) async {
    await show(tester);
    expect(line(tester), orange);

    await rightClick(tester, filters);
    expect(find.byKey(const Key('history-menu-keep')), findsOneWidget);
    expect(find.byKey(const Key('history-menu-filter-all')), findsOneWidget);
    expect(find.byKey(const Key('history-menu-tasks-heading')), findsNothing);
    for (final name in ['history', 'tasks']) {
      expect(find.byKey(Key('$name-colour-session')), findsNothing);
      expect(find.byKey(Key('$name-colour-default')), findsNothing);
      for (final hue in SectionHue.values) {
        expect(find.byKey(Key('$name-colour-${hue.name}')), findsNothing);
      }
    }
    expect(find.byType(PaletteStrip), findsOneWidget);
    // Orange ringed, and no way back while it is no choice.
    expect(
      tester.widget<PaletteStrip>(find.byType(PaletteStrip)).ringed,
      SectionHue.orange,
    );
    expect(find.byKey(const Key('historyTab-colour-default')), findsNothing);

    await tester.tap(find.byKey(const Key('historyTab-colour-teal')));
    await tester.pumpAndSettle();
    expect(find.byType(PaletteStrip), findsNothing, reason: 'closed');
    final teal = drawerLineColours(
      Brightness.light,
      const SectionPaint(hue: SectionHue.teal, step: 0, byOwner: true),
    );
    expect(line(tester), teal.line);
    expect(tester.widget<DrawerChoice>(filters).colours, teal);

    await rightClick(tester, filters);
    await tester.tap(find.byKey(const Key('historyTab-colour-default')));
    await tester.pumpAndSettle();
    expect(line(tester), orange);
  });

  /// The terminal's strip's colours alone, its handle's menu's strip,
  /// under a scope that starts from [chosen] and keeps what it chooses:
  /// the one drawer left to choose its colour.
  Future<Map<DrawerKind, DrawerColour> Function()> palette(
    WidgetTester tester, {
    DrawerColour? chosen,
  }) async {
    tester.view
      ..physicalSize = const Size(800, 600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var current = <DrawerKind, DrawerColour>{DrawerKind.terminal: ?chosen};
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: StatefulBuilder(
            builder: (context, setState) => DrawerColoursScope(
              chosen: current,
              onChoose: (kind, colour) =>
                  setState(() => current = {kind: ?colour}),
              child: Builder(
                builder: (context) => Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: drawerMenu(
                    context,
                    DrawerKind.terminal,
                    byDefault: terminals,
                    close: () {},
                  )!,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return () => current;
  }

  AgentSign sign(WidgetTester tester, String key) => tester
      .widget<AgentMark>(
        find.descendant(
          of: find.byKey(Key(key)),
          matching: find.byType(AgentMark),
        ),
      )
      .sign;

  // One strip, no items of words: «выбор цвета можно будет сделать одной
  // полоской без лишних пунктов меню» (the owner, 2026-11-22); «в меню
  // беседы сделать палитру того же размера, как в карточке агентов; текущий
  // цвет, если он по умолчанию, тоже показывать» (task 54, 2026-12-01).
  testWidgets('the terminal\'s strip: one row of the palette, the muted '
      'under it, the cells a section\'s card\'s, the default ringed, no '
      'session\'s colour', (tester) async {
    await palette(tester);
    expect(find.byKey(const Key('terminal-colour-default')), findsNothing);
    expect(find.byKey(const Key('terminal-colour-session')), findsNothing);
    Rect cell(SectionHue hue) =>
        tester.getRect(find.byKey(Key('terminal-colour-${hue.name}')));
    final first = cell(SectionHue.values.first);
    for (final hue in SectionHue.values) {
      if (!hue.muted) {
        expect(cell(hue).center.dy, closeTo(first.center.dy, 0.5));
        continue;
      }
      // «второй ряд — приглушённые» (task 54, the owner, 2026-12-03): a row
      // under the first, each muted colour under its own.
      final own = SectionHue.values[hue.index - SectionHue.pink.index];
      expect(cell(hue).left, cell(own).left, reason: hue.name);
      expect(cell(hue).top, cell(own).bottom, reason: hue.name);
    }
    expect(cell(SectionHue.orange).size, const Size(18, 14));
    expect(
      tester
          .widget<AgentMark>(
            find.descendant(
              of: find.byKey(const Key('terminal-colour-orange')),
              matching: find.byType(AgentMark),
            ),
          )
          .size,
      12,
    );
    for (final hue in SectionHue.values) {
      expect(
        sign(tester, 'terminal-colour-${hue.name}'),
        hue == terminals.hue ? AgentSign.swatchRing : AgentSign.swatch,
        reason: hue.name,
      );
    }
  });

  testWidgets('a colour of the palette goes on the terminal\'s strip, '
      'ringed, and «↺» after the palette puts the default back', (
    tester,
  ) async {
    final chosen = await palette(tester);
    await tester.tap(find.byKey(const Key('terminal-colour-blue')));
    await tester.pump();
    expect(chosen(), {
      DrawerKind.terminal: const DrawerColour.hue(SectionHue.blue),
    });
    expect(sign(tester, 'terminal-colour-blue'), AgentSign.swatchRing);
    expect(
      sign(tester, 'terminal-colour-${terminals.hue.name}'),
      AgentSign.swatch,
    );

    final back = find.byKey(const Key('terminal-colour-default'));
    expect(back, findsOneWidget);
    expect(
      tester.getRect(back).left,
      greaterThan(
        tester.getRect(find.byKey(const Key('terminal-colour-pink'))).left,
      ),
    );
    await tester.tap(back);
    await tester.pump();
    expect(chosen(), isEmpty);
  });

  testWidgets('a click with Control opens the menu, and History stays as '
      'it was', (tester) async {
    await show(tester);
    placed.clear();
    final tasks = find.byKey(const Key('history-filter-tasks'));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    final mouse = await tester.startGesture(
      tester.getCenter(tasks),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump(const Duration(milliseconds: 80));
    await mouse.up();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('history-menu-keep')), findsOneWidget);
    expect(placed, isEmpty);

    // Without Control the press is the filter's again.
    await tester.tapAt(const Offset(10, 300));
    await tester.pumpAndSettle();
    await tester.tap(tasks);
    await tester.pumpAndSettle();
    expect(placed, isNotEmpty);
  });

  /// «добавь пункты как рекомендуешь» (the owner, 2026-11-13). Its
  /// heights and what ⌘Y turned it between, there from «надо придумать как
  /// через саму ручку беседы разворачивать до полной» (2026-11-28), gave way
  /// to the buttons beside its handle: «вместо меню сделай кнопки на самой
  /// беседе» (2026-11-28), and those to its tab (2026-12-03).
  testWidgets('History\'s menu switches the keeping of conversations', (
    tester,
  ) async {
    await show(tester, keepsOnDisk: true);
    await rightClick(tester, filters);
    final keep = find.byKey(const Key('history-menu-keep'));
    expect(
      find.descendant(of: keep, matching: find.byType(AgentMark)),
      findsOneWidget,
      reason: 'a tick: kept',
    );
    await tester.tap(keep);
    await tester.pumpAndSettle();
    expect(kept, [false]);
  });

  /// «добавить в Историю фильтрацию», «размещение - ок» (the owner,
  /// 2026-11-16): the filters on the terminal's strip, in its menu too.
  testWidgets('History\'s menu has its filters, the chosen one ticked', (
    tester,
  ) async {
    await show(tester);
    await rightClick(tester, filters);
    Finder filter(String name) => find.byKey(Key('history-menu-filter-$name'));
    expect(filter('summary'), findsNothing);
    for (final (name, word) in [
      ('all', 'Всё'),
      ('tasks', 'Цели'),
      ('prompts', 'Промпты'),
    ]) {
      expect(
        find.descendant(of: filter(name), matching: find.text(word)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: filter(name), matching: find.byType(AgentMark)),
        name == 'all' ? findsOneWidget : findsNothing,
        reason: '$name ticked when chosen',
      );
    }
    await tester.tap(filter('tasks'));
    await tester.pumpAndSettle();
    expect(placed.single.filter, HistoryFilter.tasks);
  });

  /// «при первой попытке терминал из меню не открывается» (the owner,
  /// 2026-11-13): two fingers on the trackpad pan it before they press the
  /// right button, and the pan must not begin a drag.
  testWidgets('two fingers on the trackpad open the menu, and its filter '
      'is seen', (tester) async {
    await show(tester, follows: true);
    placed.clear();
    final at = tester.getCenter(filters);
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
    await tester.pumpAndSettle();
    expect(placed, isEmpty, reason: 'the menu alone');

    await tester.tap(find.byKey(const Key('history-menu-filter-tasks')));
    await tester.pumpAndSettle();
    expect(placed.single.filter, HistoryFilter.tasks);
    expect(
      tester.widget<ConversationView>(find.byType(ConversationView)).filter,
      HistoryFilter.tasks,
    );
  });

  testWidgets('before the settings are known the switch is greyed out', (
    tester,
  ) async {
    await show(tester);
    await rightClick(tester, filters);
    expect(
      tester
          .widget<MenuItemButton>(find.byKey(const Key('history-menu-keep')))
          .onPressed,
      isNull,
    );
  });

  // The colours History chose lived only where they could be chosen; its
  // menu, the filters' and the keeping's, is everywhere.
  testWidgets('with no scope the filters have History\'s menu all the same', (
    tester,
  ) async {
    await show(tester, scope: false);
    await rightClick(tester, filters);
    expect(find.byKey(const Key('history-menu-keep')), findsOneWidget);
    expect(line(tester), orange);
  });

  group('a layout keeps the drawers\' colours', () {
    WindowLayout layout() => WindowLayout(chartRows: const []);

    test('round trip, and none put back drops the key', () {
      final chosen = layout().withDrawerColour(
        DrawerKind.terminal,
        const DrawerColour.hue(SectionHue.red),
      );
      final read = WindowLayout.decode(chosen.encode())!;
      expect(read.drawerColours, {
        DrawerKind.terminal: const DrawerColour.hue(SectionHue.red),
      });
      final back = read.withDrawerColour(DrawerKind.terminal, null);
      expect(back.drawerColours, isEmpty);
      expect(
        layout().toJson().containsKey('drawer_colours'),
        isFalse,
        reason: 'nothing chosen, nothing written',
      );
    });

    test('what this build does not know is dropped, and so are the '
        'session\'s colour and the machine\'s', () {
      expect(
        drawerColoursFromJson({
          'terminal': 'sky',
          'shelf': 'red',
          // The summary's line had a colour of its own until its handle
          // went, History and its tasks until theirs were fixed: a choice
          // written then is read and forgotten.
          'summary': 'red',
          'history': 'sky',
          'tasks': 'plum',
        }),
        {DrawerKind.terminal: const DrawerColour.hue(SectionHue.sky)},
      );
      expect(drawerColoursFromJson({'terminal': 'session'}), isEmpty);
      // The tabs' colours over the centre, the window's (task 115).
      expect(
        drawerColoursFromJson({
          'consoleTab': 'red',
          'historyTab': 'teal',
          'taskTab': 'mutedViolet',
        }),
        {
          DrawerKind.consoleTab: const DrawerColour.hue(SectionHue.red),
          DrawerKind.historyTab: const DrawerColour.hue(SectionHue.teal),
          DrawerKind.taskTab: const DrawerColour.hue(SectionHue.mutedViolet),
        },
      );
      // The machine's colour is a block's, never a handle's (task 54,
      // 2026-12-03).
      expect(
        drawerColoursFromJson({
          for (final kind in DrawerKind.values) kind.name: 'machine',
        }),
        isEmpty,
      );
    });
  });
}

class _Opener implements LinkOpener {
  @override
  Future<bool> open(Uri target) async => true;

  @override
  Future<bool> select(String path) async => true;
}
