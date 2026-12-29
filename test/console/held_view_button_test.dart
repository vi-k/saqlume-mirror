import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/held_view.dart';
import 'package:saqlume/console/held_view_button.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/compact_block.dart' show HoverGround;

/// The button that turns the views of the tasks held and in progress (task
/// 237), in the bar of tabs since task 567.
void main() {
  final button = find.byType(HeldViewButton);
  late HeldView view;
  late List<HeldView> views;
  setUp(() {
    view = HeldView.full;
    views = HeldView.ofSession;
  });

  Future<void> show(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
    bool dead = false,
  }) => tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: localizationDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      // As the window has it (`LocalizedApp`): no tip at once.
      theme: ThemeData(
        tooltipTheme: const TooltipThemeData(
          waitDuration: Duration(milliseconds: 600),
        ),
      ),
      home: Material(
        child: Center(
          child: StatefulBuilder(
            builder: (context, setState) => HeldViewButton(
              view: view,
              views: views,
              colour: Colors.white,
              onView: dead ? null : (next) => setState(() => view = next),
            ),
          ),
        ),
      ),
    ),
  );

  // «в Беседе нужно вернуть режим "В строку". только в Беседе» (the owner,
  // 2026-12-29, task 608).
  testWidgets("presses go round a Conversation's three views and a project's "
      'two, the button standing still', (tester) async {
    const full = HeldView.full;
    const compact = HeldView.compact;
    for (final (of, round) in [
      (HeldView.ofSession, [compact, HeldView.line, full, compact]),
      (HeldView.ofProject, [compact, full, compact]),
    ]) {
      view = full;
      views = of;
      await tester.pumpWidget(const SizedBox.shrink());
      await show(tester);
      final at = tester.getRect(button);
      for (final next in round) {
        await tester.tapAt(at.center, kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
        expect(view, next, reason: '$of');
        expect(tester.getRect(button), at);
      }
    }
  });

  // Task 237, finding 3 of its review: speech named the button and could not
  // press it, its press cut off with what it said.
  testWidgets('speech presses the button by its tip, round the views', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await show(tester);
    for (final (tip, next) in [
      ('Compact', HeldView.compact),
      ('In a line', HeldView.line),
      ('In full', HeldView.full),
    ]) {
      final said = find.semantics.byLabel(tip);
      expect(
        said.evaluate().single.getSemanticsData(),
        isSemantics(isButton: true, hasTapAction: true, label: tip),
      );
      tester.semantics.tap(said);
      await tester.pumpAndSettle();
      expect(view, next, reason: tip);
    }
    handle.dispose();
  });

  testWidgets("the button's sign and tip name the view it goes to, in "
      'English and in Russian', (tester) async {
    for (final (locale, tips) in [
      (const Locale('en'), ['Compact', 'In a line', 'In full']),
      (const Locale('ru'), ['Компактно', 'В строку', 'Полностью']),
    ]) {
      for (final (index, of) in HeldView.ofSession.indexed) {
        view = of;
        await tester.pumpWidget(const SizedBox.shrink());
        await show(tester, locale: locale);
        await tester.pumpAndSettle();
        final tip = tester.widget<Tooltip>(
          find.descendant(of: button, matching: find.byType(Tooltip)),
        );
        expect(tip.message, tips[index], reason: '$locale $of');
        final sign = tester.widget<Icon>(
          find.descendant(of: button, matching: find.byType(Icon)),
        );
        expect(
          sign.icon,
          [Icons.format_list_bulleted, Icons.apps, Icons.menu][index],
        );
      }
    }
  });

  // «под указателем подсвечена» (the design of task 261): the ground the
  // window's small buttons wear under the pointer ([HoverGround]).
  testWidgets('it is lit under the pointer, the hand over it', (tester) async {
    await show(tester);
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
    expect(
      RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
      SystemMouseCursors.click,
    );
    await mouse.moveTo(Offset.zero);
    await tester.pump();
    expect(ground(), isNull);
  });
}
