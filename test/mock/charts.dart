import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/core/made_up_history.dart';
import 'package:saqlume/core/model/rule_catalogue.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/shared/charts/incident_ribbon.dart';
import 'package:saqlume/shared/charts/metric_chart.dart';

/// The made-up day, as a picture of both charts in both themes.
///
/// The day itself is `lib/core/made_up_history.dart` — the same one the panel
/// draws when `compactMadeUpCharts` is set in the app's defaults.
/// This is the other way of looking at it: both themes at once, and the
/// compressed-memory line in every colour that was under consideration, which
/// is a comparison a running panel cannot show.
///
/// A generator, not a test: it asserts nothing and `flutter test` does not
/// collect it, because the name does not end in `_test`. Run it by name:
///
/// ```sh
/// flutter test test/mock/charts.dart
/// ```
///
/// It writes `build/chart-mock/*.png`, one picture per theme.
void main() {
  final outputDirectory = Directory(
    Platform.environment['MOCK_OUT'] ?? 'build/chart-mock',
  );

  /// Fixed, so two runs differ only where the code does.
  final end = DateTime.utc(2026, 9, 3, 14);
  const totalBytes = madeUpMemoryTotalBytes;
  final series = madeUpHostSeries(end: end, totalBytes: totalBytes);
  final incidents = madeUpIncidents(end: end);

  /// The colours the second reading was judged in. The first is what the code
  /// carries now; the last is what it carried before, kept so the two can be
  /// compared rather than remembered.
  const candidates = <(String, Color)>[
    ('coolColour #3D6BE5 — blue', Color(0xFF3D6BE5)),
    ('#7C4DFF — violet', Color(0xFF7C4DFF)),
    ('#0EA5E9 — sky', Color(0xFF0EA5E9)),
    ('#8B5A00 — bronze', Color(0xFF8B5A00)),
    ('#14532D — the dark green it was', Color(0xFF14532D)),
  ];

  Widget titled(String text, Widget child) => Builder(
    builder: (context) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(text, style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 6),
        child,
        const SizedBox(height: 18),
      ],
    ),
  );

  Widget withRibbon(Widget chart, Set<String> rules, bool labelledInBytes) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          chart,
          IncidentRibbon(
            incidents: incidents,
            rules: rules,
            series: series,
            now: end,
          ),
        ],
      );

  final sheet = Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      titled(
        'Processor — coloured by the load rule, ribbon below',
        withRibbon(
          MetricChart(
            series: series,
            now: end,
            bands: LoadBands.fallback,
            labelsAcross: 8,
          ),
          ChartRules.processor,
          false,
        ),
      ),
      titled(
        "Memory — coloured by the kernel's pressure, swap growth below",
        withRibbon(
          MetricChart.memory(
            series: series,
            now: end,
            totalBytes: totalBytes,
            labelsAcross: 8,
          ),
          ChartRules.memory,
          true,
        ),
      ),
      Builder(
        builder: (context) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(
            'Compressed memory — the colour under consideration',
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
      ),
      for (final (name, colour) in candidates)
        titled(
          name,
          MetricChart.memory(
            series: series,
            now: end,
            totalBytes: totalBytes,
            height: 116,
            showTimeLabels: false,
            secondColour: colour,
          ),
        ),
    ],
  );

  /// A real typeface, because the picture is looked at rather than compared.
  ///
  /// A widget test draws every glyph as a filled box, which says nothing about
  /// which chart is which. The machine's own Arial carries Latin and Cyrillic
  /// both, so the labels read in either language.
  var fontLoaded = false;
  Future<void> loadTheFont() async {
    // Once for the process: the engine keeps the family, and asking it to
    // register the same name a second time is what left the second picture in
    // boxes.
    if (fontLoaded) return;
    final file = File('/System/Library/Fonts/Supplemental/Arial.ttf');
    if (!file.existsSync()) return;
    final bytes = file.readAsBytesSync();
    await (FontLoader('mock')
          ..addFont(Future.value(ByteData.view(bytes.buffer))))
        .load();
    fontLoaded = true;
  }

  ThemeData readable(ThemeData theme) =>
      theme.copyWith(textTheme: theme.textTheme.apply(fontFamily: 'mock'));

  Future<void> write(WidgetTester tester, ThemeMode mode, String name) async {
    const size = Size(920, 1350);
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await loadTheFont();
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: readable(saqlumeTheme),
        darkTheme: readable(saqlumeDarkTheme),
        themeMode: mode,
        locale: const Locale('ru'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => RepaintBoundary(
            key: const Key('sheet'),
            // The boundary carries the ground itself: anything painted outside
            // it — a scaffold's background, say — is not in the picture, and a
            // light theme captured without one comes out on black. A [Material]
            // rather than a coloured box, because it is also the default text
            // style everything below inherits.
            child: Material(
              color: Theme.of(context).colorScheme.surface,
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: sheet,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final boundary =
        tester.firstRenderObject(find.byKey(const Key('sheet')))
            as RenderRepaintBoundary;
    // Inside `runAsync`, because turning a layer into pixels and writing them
    // out is real work on a real clock. Awaited in the test's own fake time it
    // still produced the file, and then held the case open until the ten-minute
    // timeout killed it.
    final file = File('${outputDirectory.path}/$name.png');
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      outputDirectory.createSync(recursive: true);
      file.writeAsBytesSync(bytes!.buffer.asUint8List());
    });
    // The path is the point of the run, so it is said rather than left in a
    // directory listing.
    // ignore: avoid_print
    print('wrote ${file.absolute.path}');
  }

  testWidgets('light', (tester) async {
    await write(tester, ThemeMode.light, 'charts-light');
  });

  testWidgets('dark', (tester) async {
    await write(tester, ThemeMode.dark, 'charts-dark');
  });
}
