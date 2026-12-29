import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localized_app.dart' show saqlumeTheme;
import 'package:saqlume/core/model/window_values.dart';
import 'package:saqlume/dashboard/dashboard_theme.dart';
import 'package:saqlume/panel/compact_block.dart' show oneRowHeight;
import 'package:saqlume/shared/window_measure.dart';

/// The owner's font size and density as the parts of the window read them
/// (task 565).
void main() {
  WindowValues said(Map<String, Object?> json) => WindowValues.fromJson(json)!;

  /// What a widget [under] the window drawn by [values] reads.
  Future<({WindowMeasure measure, TextScaler text, ThemeData theme})> read(
    WidgetTester tester,
    WindowValues values, {
    TextScaler system = TextScaler.noScaling,
    Widget Function(Widget child)? under,
  }) async {
    late ({WindowMeasure measure, TextScaler text, ThemeData theme}) read;
    final leaf = Builder(
      builder: (context) {
        read = (
          measure: WindowMeasure.of(context),
          text: MediaQuery.textScalerOf(context),
          theme: Theme.of(context),
        );
        return const SizedBox.shrink();
      },
    );
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(textScaler: system),
        child: Theme(
          data: dashboardLightTheme,
          child: WindowMeasured(
            values: values,
            child: under == null ? leaf : under(leaf),
          ),
        ),
      ),
    );
    return read;
  }

  test('the usual density at 13 points changes no number of the code', () {
    const measure = WindowMeasure();
    for (final points in [1.0, 13.5, 18.0, 22.0]) {
      expect(measure(points), points);
      expect(measure.gap(points.roundToDouble()), points.roundToDouble());
      expect(measure.card(points.roundToDouble()), points.roundToDouble());
    }
    expect(measure.rowAirAbove, 0);
    expect(measure.rowAirBelow, 2);
    expect(measure.groupGap, 9);
    expect(measure.listLine, 36);
  });

  test('each density has its own air, and all of it is whole points', () {
    for (final (density, above, below, group, line, gap, card) in [
      (WindowDensity.tight, 0.0, 0.0, 5.0, 28.0, 3.0, 8.0),
      (WindowDensity.usual, 0.0, 2.0, 9.0, 36.0, 6.0, 12.0),
      (WindowDensity.roomy, 2.0, 4.0, 13.0, 44.0, 10.0, 16.0),
    ]) {
      final measure = WindowMeasure(density: density);
      expect(measure.rowAirAbove, above, reason: '$density');
      expect(measure.rowAirBelow, below, reason: '$density');
      expect(measure.groupGap, group, reason: '$density');
      expect(measure.listLine, line, reason: '$density');
      expect(measure.gap(6), gap, reason: '$density');
      expect(measure.card(12), card, reason: '$density');
      // The density moves the air alone, never the words or the signs.
      expect(measure(18), 18, reason: '$density');
    }
  });

  test('a line of the window is whole points at every font size', () {
    for (var size = 11; size <= 18; size++) {
      final measure = WindowMeasure(scale: size / 13);
      expect(measure(18), (18 * size / 13).roundToDouble());
      expect(measure.rowAirBelow, 2, reason: 'the air is the density’s');
    }
  });

  testWidgets('at 13 points the text keeps the computer’s own scale', (
    tester,
  ) async {
    const system = TextScaler.linear(1.25);
    final drawn = await read(tester, const WindowValues(), system: system);
    expect(drawn.text, same(system));
    expect(drawn.measure, const WindowMeasure(system: system));
    expect(drawn.theme.listTileTheme.minTileHeight, 36);
    expect(drawn.theme.iconTheme.applyTextScaling, isNot(true));
  });

  testWidgets('another size scales the words over the computer’s scale', (
    tester,
  ) async {
    final drawn = await read(
      tester,
      said({'window.font_size': 18}),
      system: const TextScaler.linear(2),
    );
    expect(drawn.text.scale(13), closeTo(36, 1e-9));
    expect(drawn.theme.iconTheme.applyTextScaling, isTrue);
  });

  testWidgets('smaller words stop at ten points, and none grows', (
    tester,
  ) async {
    final text = (await read(tester, said({'window.font_size': 11}))).text;
    expect(text.scale(13), closeTo(11, 1e-9));
    // 11 × 11/13 is 9.3: ten.
    expect(text.scale(11), 10);
    expect(text.scale(10), 10);
    expect(text.scale(7), 7);
  });

  testWidgets('a list of the settings takes the density’s line', (
    tester,
  ) async {
    final drawn = await read(tester, said({'window.density': 'tight'}));
    expect(drawn.theme.listTileTheme.minTileHeight, 28);
    expect(drawn.text, TextScaler.noScaling);
  });

  testWidgets('the contents keep their size, and a menu over them does not', (
    tester,
  ) async {
    const system = TextScaler.linear(1.5);
    final values = said({'window.font_size': 18, 'window.density': 'roomy'});
    final contents = await read(
      tester,
      values,
      system: system,
      under: (child) => ContentMeasured(child: child),
    );
    expect(contents.text, same(system));
    expect(contents.measure, const WindowMeasure(system: system));

    final menu = await read(
      tester,
      values,
      system: system,
      under: (child) => ContentMeasured(
        child: ContentMeasured(child: WindowSized(child: child)),
      ),
    );
    expect(menu.text.scale(13), closeTo(27, 1e-9));
    expect(menu.measure.density, WindowDensity.roomy);
    expect(menu.measure.scale, 18 / 13);

    final page = await read(
      tester,
      values,
      system: system,
      under: (child) => ContentMeasured(contents: false, child: child),
    );
    expect(page.text.scale(13), closeTo(27, 1e-9));
    expect(page.measure.scale, 18 / 13);
  });

  testWidgets('a theme put under the window’s keeps its icons growing', (
    tester,
  ) async {
    Widget under(Widget child) => Builder(
      builder: (context) =>
          Theme(data: measuredTheme(context, saqlumeTheme), child: child),
    );
    final large = await read(
      tester,
      said({'window.font_size': 18}),
      under: under,
    );
    expect(large.theme.iconTheme.applyTextScaling, isTrue);
    expect(large.theme.colorScheme, saqlumeTheme.colorScheme);
    final plain = await read(tester, const WindowValues(), under: under);
    expect(plain.theme.iconTheme.applyTextScaling, isNot(true));
  });

  for (final lazy in [false, true]) {
    testWidgets('a scrolled list${lazy ? ' built as it shows' : ''} goes on '
        'from its row at another density or font size', (tester) async {
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      Widget row(int at) => Builder(
        builder: (context) => SizedBox(
          key: ValueKey(at),
          height: oneRowHeight(WindowMeasure.of(context)),
          child: Text('$at'),
        ),
      );
      final list = lazy
          ? ListView.builder(
              controller: scroll,
              itemCount: 400,
              itemBuilder: (_, at) => row(at),
            )
          : SingleChildScrollView(
              controller: scroll,
              child: Column(
                children: [for (var at = 0; at < 400; at++) row(at)],
              ),
            );
      Future<void> draw(Map<String, Object?> values) async {
        await tester.pumpWidget(
          MaterialApp(
            home: WindowMeasured(values: said(values), child: list),
          ),
        );
        await tester.pumpAndSettle();
      }

      double top(int at) => tester.getTopLeft(find.byKey(ValueKey(at))).dy;
      await draw({'window.font_size': 13});
      scroll.jumpTo(18 * 20 + 10);
      await tester.pump();
      expect(top(18), -10);

      await draw({'window.density': 'roomy'});
      expect(top(18), closeTo(-12, 1));
      await draw({'window.density': 'roomy', 'window.font_size': 18});
      expect(top(18), inInclusiveRange(-17, -14));
      await draw({'window.font_size': 13});
      expect(top(18), closeTo(-10, 1));

      scroll.jumpTo(0);
      await draw({'window.density': 'roomy'});
      expect(scroll.offset, 0, reason: 'its top is its top');
    });
  }

  testWidgets('the contents are not scrolled with the window’s lists', (
    tester,
  ) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    Future<void> draw(String density) async {
      await tester.pumpWidget(
        MaterialApp(
          home: WindowMeasured(
            values: said({'window.density': density}),
            child: ContentMeasured(
              child: SingleChildScrollView(
                controller: scroll,
                child: const SizedBox(height: 4000),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await draw('usual');
    scroll.jumpTo(700);
    await draw('roomy');
    expect(scroll.offset, 700);
  });
}
