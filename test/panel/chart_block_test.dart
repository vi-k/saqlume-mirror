import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/core/model/host_series.dart';
import 'package:saqlume/panel/blocks/chart_block.dart';
import 'package:saqlume/panel/blocks/machine_block.dart';
import 'package:saqlume/shared/charts/machine_lanes.dart';

/// The number right of a chart's name says over it what it is: the Overview's
/// tile has another beside it, and nothing said why (task 515).
void main() {
  final start = DateTime.utc(2026, 9, 8);
  const gb = 1024 * 1024 * 1024;

  HostSeries seriesOf(int seconds) => HostSeries(
    bucketSeconds: seconds,
    buckets: [
      HostSeriesBucket(
        start: start,
        sampleCount: 12,
        cpuPercentAverage: 41,
        cpuPercentPeak: 60,
        memoryUsedBytesAverage: 25 * gb,
        memoryUsedBytesPeak: 26 * gb,
        swapDeltaBytes: 0,
      ),
    ],
  );

  Future<void> show(WidgetTester tester, Widget block) => tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: localizationDelegates,
      home: Scaffold(body: block),
    ),
  );

  String tipOver(WidgetTester tester, String value) => tester
      .widget<Tooltip>(
        find
            .ancestor(of: find.text(value), matching: find.byType(Tooltip))
            .first,
      )
      .message!;

  for (final (seconds, said) in [(60, '1 min'), (300, '5 min')]) {
    testWidgets('over $said the number of either chart is said to be an '
        'average of so much', (tester) async {
      final series = seriesOf(seconds);
      final tip =
          "Average over the chart's current interval, up to $said.\n"
          'The last reading is on the Overview tile.';
      await show(tester, ProcessorBlock(series: series, now: start));
      expect(tipOver(tester, '41%'), tip);
      await show(tester, MemoryBlock(series: series, now: start));
      expect(tipOver(tester, '25.0 GB'), tip);
    });
  }

  testWidgets('a series of single readings calls none of them an average', (
    tester,
  ) async {
    await show(tester, ProcessorBlock(series: seriesOf(5), now: start));
    expect(tipOver(tester, '41%'), isEmpty);
  });

  testWidgets("a state's word is no average", (tester) async {
    await show(
      tester,
      MachineStateBlock(
        kind: MachineChartKind.thermal,
        series: seriesOf(60),
        now: start,
      ),
    );
    final frame = tester.widget<ChartFrame>(find.byType(ChartFrame));
    expect(frame.value, isNotNull);
    expect(frame.valueTooltip, isNull);
  });
}
