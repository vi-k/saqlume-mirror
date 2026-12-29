import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/core/model/host_sample.dart';
import 'package:saqlume/core/model/host_series.dart';
import 'package:saqlume/panel/blocks/chart_block.dart';
import 'package:saqlume/panel/blocks/machine_block.dart';
import 'package:saqlume/shared/charts/chart_time_axis.dart';
import 'package:saqlume/shared/charts/machine_lanes.dart';
import 'package:saqlume/shared/charts/state_chart.dart';

import '../support/snapshot_fixtures.dart';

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

  /// Task 565: the last interval of a week is a quarter of an hour.
  testWidgets('beside a chart stands the last reading, not the average of its '
      'last interval', (tester) async {
    final reading = HostSample.fromJson(
      hostSampleJson(
        cpuPercent: 7,
        memoryUsedBytes: 12 * gb,
        thermalState: 'serious',
      ),
    );
    final series = seriesOf(840);
    await show(
      tester,
      Column(
        children: [
          ProcessorBlock(series: series, now: start, reading: reading),
          MemoryBlock(series: series, now: start, reading: reading),
          MachineStateBlock(
            kind: MachineChartKind.thermal,
            series: series,
            now: start,
            reading: reading,
          ),
        ],
      ),
    );
    final frames = tester
        .widgetList<ChartFrame>(find.byType(ChartFrame))
        .toList();
    expect(frames.first.value!.text, '7%');
    expect(frames[1].value!.text, '12.0 GB');
    final thermal = tester.widget<StateChart>(find.byType(StateChart));
    expect(frames.last.value!.text, thermal.lanes.single.stepLabels![2]);
    expect(frames.map((frame) => frame.valueTooltip), everyElement(isNull));
  });

  testWidgets('a week of which an hour was measured is drawn a week wide, '
      'with a line a day', (tester) async {
    final end = start.add(const Duration(hours: 1));
    final from = end.subtract(const Duration(days: 7));
    final series = HostSeries(
      bucketSeconds: 1800,
      buckets: [
        for (final minutes in [0, 30])
          HostSeriesBucket(
            start: start.add(Duration(minutes: minutes)),
            sampleCount: 1,
            cpuPercentAverage: 10,
            cpuPercentPeak: 20,
            memoryUsedBytesAverage: gb,
            memoryUsedBytesPeak: gb,
            swapDeltaBytes: 0,
            memoryPressure: minutes == 0
                ? MemoryPressureLevel.normal
                : MemoryPressureLevel.critical,
          ),
      ],
    ).startingAt(from);
    await show(
      tester,
      Column(
        children: [
          MemoryBlock(series: series, now: end, memoryTotalBytes: 4 * gb),
          MachineStateBlock(
            kind: MachineChartKind.thermal,
            series: series,
            now: end,
          ),
        ],
      ),
    );
    final charts = tester
        .widgetList<LineChart>(find.byType(LineChart))
        .map((chart) => chart.data)
        .toList();
    expect(charts, hasLength(2));
    for (final data in charts) {
      expect(data.minX, from.millisecondsSinceEpoch);
      expect(data.maxX, end.millisecondsSinceEpoch);
      expect(data.gridData.drawVerticalLine, isFalse);
      expect(
        data.extraLinesData.verticalLines.map((line) => line.x),
        chartTimeGrid(from, end).marks.map((at) => at.millisecondsSinceEpoch),
      );
      expect(data.extraLinesData.verticalLines, hasLength(7));
    }
    // The colours lie along the line itself, and it is an hour long: the
    // calm half of it is not red.
    final line = charts.first.lineBarsData[1].gradient! as LinearGradient;
    expect(line.stops, [0, 1, 1, 1]);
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
