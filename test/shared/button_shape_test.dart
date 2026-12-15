import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/action_log.dart';
import 'package:saqlume/app/app_dialog.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/dashboard/dashboard_theme.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/section_colours.dart';
import 'package:saqlume/panel/compact_block.dart';
import 'package:saqlume/panel/palette_strip.dart';

void main() {
  /// The shape the ink of [button] is clipped to, as it is drawn.
  ShapeBorder? drawn(WidgetTester tester, Finder button) => tester
      .widget<Material>(
        find.descendant(of: button, matching: find.byType(Material)).first,
      )
      .shape;

  Matcher eased(double radius) => isA<RoundedRectangleBorder>().having(
    (shape) => shape.borderRadius,
    'borderRadius',
    BorderRadius.circular(radius),
  );

  /// «все кнопки у нас прямоугольные с закруглёнными углами» (the owner,
  /// 2026-12-12): a button that names no shape of its own takes the theme's,
  /// not Material's circle or pill.
  for (final (name, theme) in [
    ('window light', saqlumeTheme),
    ('window dark', saqlumeDarkTheme),
    ('dashboard light', dashboardLightTheme),
    ('dashboard dark', dashboardDarkTheme),
  ]) {
    testWidgets('no button is round in the $name theme', (tester) async {
      final buttons = <Widget>[
        IconButton(onPressed: () {}, icon: const Icon(Icons.add)),
        TextButton(onPressed: () {}, child: const Text('text')),
        FilledButton(onPressed: () {}, child: const Text('filled')),
        FilledButton.tonal(onPressed: () {}, child: const Text('tonal')),
        OutlinedButton(onPressed: () {}, child: const Text('outlined')),
        ElevatedButton(onPressed: () {}, child: const Text('elevated')),
      ];
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Material(child: Column(children: buttons)),
        ),
      );
      for (final button in buttons) {
        expect(
          drawn(tester, find.byWidget(button)),
          eased(6),
          reason: '${button.runtimeType}',
        );
      }
    });
  }

  testWidgets("a dialog's buttons keep the shape", (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: saqlumeTheme,
        home: AppDialog(
          title: 'title',
          actions: [
            TextButton(onPressed: () {}, child: const Text('no')),
            FilledButton(onPressed: () {}, child: const Text('yes')),
          ],
          children: const [Text('body')],
        ),
      ),
    );
    expect(drawn(tester, find.byType(TextButton)), eased(6));
    expect(drawn(tester, find.byType(FilledButton)), eased(6));
  });

  /// As low as a row, a button with the theme's corners would read as a pill:
  /// ▶ and the bin of a task's page were circles.
  testWidgets('a button on a row has small corners', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: saqlumeTheme,
        home: Material(
          child: Center(
            child: RowAction.sign(
              act: null,
              sign: const Icon(Icons.play_arrow),
              tooltip: 'play',
              onPressed: () {},
            ),
          ),
        ),
      ),
    );
    expect(drawn(tester, find.byType(IconButton)), eased(3));
  });

  /// «кажется кнопки цветов палитры, наоборот, квадратные, с прямыми углами»
  /// (the owner, 2026-12-12): the ink of a cell, as of every button on
  /// a heading.
  testWidgets("the palette's colours have small corners", (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: saqlumeTheme,
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: PaletteStrip(
            place: ActOf.section,
            hueKey: (hue) => ValueKey(hue),
            ringed: null,
            onHue: (_) {},
          ),
        ),
      ),
    );
    for (final hue in SectionHue.values) {
      final ink = find.descendant(
        of: find.byKey(ValueKey(hue)),
        matching: find.byType(InkWell),
      );
      expect(
        tester.widget<InkWell>(ink).borderRadius,
        BorderRadius.circular(3),
        reason: hue.name,
      );
    }
  });
}
