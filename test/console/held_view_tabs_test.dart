import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_palette.dart';
import 'package:saqlume/console/held_view_tabs.dart';
import 'package:saqlume/core/model/held_view.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart';
import 'package:saqlume/panel/compact_block.dart' show HoverGround;

/// The tabs of the views of the tasks held and in progress (task 619).
void main() {
  final tabs = find.byType(HeldViewTabs);
  Finder tab(HeldView view) => find.byKey(ValueKey('held-view-${view.name}'));
  late HeldView view;
  final chosen = <HeldView>[];
  setUp(() {
    view = HeldView.full;
    chosen.clear();
  });

  Future<void> show(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
    ({Color words, Color quiet})? band,
    bool tight = false,
  }) => tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: localizationDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Material(
        child: Center(
          child: StatefulBuilder(
            builder: (context, setState) => HeldViewTabs(
              view: view,
              band: band,
              tight: tight,
              onView: (next) => setState(() {
                chosen.add(next);
                view = next;
              }),
            ),
          ),
        ),
      ),
    ),
  );

  testWidgets('a press on each turns to it, the one lit is told too, and the '
      'tabs stand still', (tester) async {
    await show(tester);
    final at = [for (final each in HeldView.values) tester.getRect(tab(each))];
    const round = [
      HeldView.line,
      HeldView.compact,
      HeldView.compact,
      HeldView.full,
    ];
    for (final next in round) {
      await tester.tap(tab(next), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(view, next);
      expect([
        for (final each in HeldView.values) tester.getRect(tab(each)),
      ], at);
    }
    expect(chosen, round);
  });

  // «кнопки нажимаются с задержкой» (the owner, 2026-12-29): what turns the
  // board takes long, so the press is on the screen before it begins.
  testWidgets('the one pressed is lit a frame before the view is told', (
    tester,
  ) async {
    final lit = <HeldView, HeldView>{};
    HeldView litNow() => HeldView.values.singleWhere(
      (each) => tester
          .widgetList<Semantics>(
            find.descendant(of: tabs, matching: find.byType(Semantics)),
          )
          .any(
            (says) =>
                says.properties.selected == true &&
                says.properties.label ==
                    HeldViewTabs.nameOf(
                      AppLocalizations.of(tester.element(tabs))!,
                      each,
                    ),
          ),
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: Center(
            child: HeldViewTabs(
              view: HeldView.full,
              onView: (next) => lit[next] = litNow(),
            ),
          ),
        ),
      ),
    );
    await tester.tap(tab(HeldView.line));
    expect(lit, isEmpty);
    await tester.pump();
    expect(lit, {HeldView.line: HeldView.line});
    // Whoever is told did not turn it: the view is as it was.
    await tester.pump();
    expect(litNow(), HeldView.full);
  });

  testWidgets('speech names each, says which is lit, and presses it', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    for (final (locale, names) in [
      (const Locale('en'), ['In full', 'Compact', 'In a line']),
      (const Locale('ru'), ['Полностью', 'Компактно', 'В строку']),
    ]) {
      await tester.pumpWidget(const SizedBox.shrink());
      await show(tester, locale: locale);
      await tester.pumpAndSettle();
      for (final (index, name) in names.indexed.toList().reversed) {
        final said = find.semantics.byLabel(name);
        tester.semantics.tap(said);
        await tester.pumpAndSettle();
        expect(view, HeldView.values[index], reason: name);
        for (final other in names) {
          expect(
            find.semantics.byLabel(other).evaluate().single.getSemanticsData(),
            isSemantics(
              isButton: true,
              hasTapAction: true,
              label: other,
              isSelected: other == name,
            ),
          );
        }
        expect(
          tester
              .widgetList<Tooltip>(
                find.descendant(of: tabs, matching: find.byType(Tooltip)),
              )
              .map((tip) => tip.message),
          names,
        );
      }
    }
    handle.dispose();
  });

  testWidgets('the one lit stands on the ground of the consoles in the bar, '
      "over a line in the epic's words on its band", (tester) async {
    BoxDecoration of(HeldView view) =>
        tester
                .widget<Container>(
                  find.descendant(
                    of: tab(view),
                    matching: find.byType(Container),
                  ),
                )
                .decoration!
            as BoxDecoration;
    Color? ink(HeldView view) => tester
        .widget<AgentMark>(
          find.descendant(of: tab(view), matching: find.byType(AgentMark)),
        )
        .color;
    view = HeldView.compact;
    await show(tester);
    final theme = Theme.of(tester.element(tabs));
    expect(
      [for (final each in HeldView.values) of(each).color],
      [null, consoleTheme(theme.brightness).background, null],
    );
    expect(ink(HeldView.compact), theme.colorScheme.onSurface);
    expect(ink(HeldView.line), theme.colorScheme.onSurfaceVariant);

    const band = (words: Color(0xFF112233), quiet: Color(0xFF445566));
    await show(tester, band: band);
    expect(
      [
        for (final each in HeldView.values)
          (of(each).border! as Border).bottom.color,
      ],
      [Colors.transparent, band.words, Colors.transparent],
    );
    expect(ink(HeldView.compact), band.words);
    expect(ink(HeldView.full), band.quiet);
  });

  testWidgets('they are as wide as they say, tight or not', (tester) async {
    for (final tight in [false, true]) {
      await show(tester, tight: tight);
      expect(
        tester.getSize(tabs).width,
        HeldViewTabs.widthOf(tester.element(tabs), tight: tight),
      );
    }
  });

  testWidgets('each is lit under the pointer, the hand over it', (
    tester,
  ) async {
    await show(tester);
    Color? ground(HeldView view) =>
        (tester
                    .widget<DecoratedBox>(
                      find
                          .descendant(
                            of: tab(view),
                            matching: find.byType(DecoratedBox),
                          )
                          .first,
                    )
                    .decoration
                as BoxDecoration)
            .color;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(tab(HeldView.line)));
    await tester.pump();
    expect(
      ground(HeldView.line),
      HoverGround.colour(Theme.of(tester.element(tabs))),
    );
    expect(ground(HeldView.compact), isNull);
    expect(
      RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
      SystemMouseCursors.click,
    );
  });
}
