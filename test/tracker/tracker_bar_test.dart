import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/section_colours.dart';
import 'package:saqlume/tracker/tracker_bar.dart';
import 'package:saqlume/tracker/tracker_model.dart';

void main() {
  /// Speech presses a mode as a pointer does: a segment that says it is a
  /// button can be pressed by VoiceOver too (the review of task 271).
  testWidgets('a mode that can be chosen is pressed by speech too', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    TrackerMode? picked;
    late String label;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: Builder(
            builder: (context) {
              label = AppLocalizations.of(context)!.trackerWorkOnItsOwn;
              return Center(
                child: TrackerModeToggle(
                  mode: TrackerMode.interactive,
                  look: TrackerBarLook.of(
                    Theme.of(context),
                    const SectionPaint(
                      hue: SectionHue.grey,
                      step: 0,
                      byOwner: false,
                    ),
                  ),
                  keyPrefix: 'bar',
                  onChoose: (mode) => picked = mode,
                ),
              );
            },
          ),
        ),
      ),
    );
    final button = find.semantics.byLabel(label);
    expect(
      button.evaluate().single,
      isSemantics(isButton: true, hasTapAction: true),
    );
    tester.semantics.tap(button);
    await tester.pump();
    expect(picked, TrackerMode.auto);
    semantics.dispose();
  });

  group('the bar wraps', () {
    Widget box(String key, double width) =>
        SizedBox(key: ValueKey(key), width: width, height: 20);
    Widget line() => const TrackerBarSeparator(colour: Color(0xFF808080));

    /// [children] on a bar [width] wide, as [direction] writes.
    Future<void> pump(
      WidgetTester tester,
      List<Widget> children, {
      double width = 100,
      TextDirection direction = TextDirection.ltr,
    }) => tester.pumpWidget(
      Directionality(
        textDirection: direction,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            child: TrackerBarWrap(
              key: const ValueKey('bar'),
              children: children,
            ),
          ),
        ),
      ),
    );

    /// The separators that show, their rects in their order.
    List<Rect> shown(WidgetTester tester) => [
      for (final element in find.byType(TrackerBarSeparator).evaluate())
        if (tester.getRect(find.byElementPredicate((e) => e == element))
            case final rect when !rect.isEmpty)
          rect,
    ];

    Rect rect(WidgetTester tester, String key) =>
        tester.getRect(find.byKey(ValueKey(key)));

    testWidgets('a separator stands between two on a line', (tester) async {
      await pump(tester, [box('a', 40), line(), box('b', 40)]);
      expect(shown(tester), [const Rect.fromLTWH(40, 4, 9, 12)]);
      expect(rect(tester, 'b').left, 49);
      expect(tester.getSize(find.byKey(const ValueKey('bar'))).height, 20);
    });

    testWidgets('one that would begin the next line shows nothing', (
      tester,
    ) async {
      await pump(tester, [
        box('a', 40),
        line(),
        box('b', 40),
        line(),
        box('c', 40),
      ]);
      expect(shown(tester), [const Rect.fromLTWH(40, 4, 9, 12)]);
      expect(rect(tester, 'c'), const Rect.fromLTWH(0, 22, 40, 20));
    });

    // In a plain Wrap the line fits after «a», and «b» begins the next.
    testWidgets('one that would end a line shows nothing', (tester) async {
      await pump(tester, [box('a', 40), line(), box('b', 60)]);
      expect(shown(tester), isEmpty);
      expect(rect(tester, 'b'), const Rect.fromLTWH(0, 22, 60, 20));
    });

    testWidgets('one at either end or after another shows nothing', (
      tester,
    ) async {
      await pump(tester, [
        line(),
        box('a', 30),
        line(),
        line(),
        box('b', 30),
        line(),
      ]);
      expect(shown(tester), [const Rect.fromLTWH(30, 4, 9, 12)]);
      expect(rect(tester, 'a').left, 0);
      expect(rect(tester, 'b').left, 39);
    });

    testWidgets('right to left, the line starts at the right', (tester) async {
      await pump(tester, [
        box('a', 40),
        line(),
        box('b', 40),
        line(),
        box('c', 40),
      ], direction: TextDirection.rtl);
      expect(rect(tester, 'a').right, 100);
      expect(shown(tester), [const Rect.fromLTWH(51, 4, 9, 12)]);
      expect(rect(tester, 'b').left, 11);
      expect(rect(tester, 'c'), const Rect.fromLTWH(60, 22, 40, 20));
    });

    testWidgets('its widths count the separators between', (tester) async {
      await pump(tester, [line(), box('a', 40), line(), box('b', 30), line()]);
      final bar = tester.renderObject<RenderBox>(
        find.byKey(const ValueKey('bar')),
      );
      expect(bar.getMaxIntrinsicWidth(double.infinity), 79);
      expect(bar.getMinIntrinsicWidth(double.infinity), 40);
      expect(bar.getMinIntrinsicHeight(60), 42);
    });
  });
}
