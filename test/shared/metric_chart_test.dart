import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/core/model/host_sample.dart';
import 'package:saqlume/core/model/host_series.dart';
import 'package:saqlume/core/model/rule_catalogue.dart';
import 'package:saqlume/shared/charts/chart_time_axis.dart';
import 'package:saqlume/shared/charts/incident_ribbon.dart';
import 'package:saqlume/shared/charts/machine_lanes.dart';
import 'package:saqlume/shared/charts/metric_chart.dart';

import '../support/contrast.dart';

void main() {
  HostSeriesBucket bucketAt(String start, double average) => HostSeriesBucket(
    start: DateTime.parse(start),
    sampleCount: 60,
    cpuPercentAverage: average,
    cpuPercentPeak: average + 10,
    memoryUsedBytesAverage: 1024,
    memoryUsedBytesPeak: 2048,
    swapDeltaBytes: 0,
  );

  /// Task 565: a week of lines ten minutes apart is a thousand of them.
  group('the vertical lines go by how long the chart is', () {
    final end = DateTime(2026, 8, 24, 9, 7);
    ChartTimeGrid over(Duration span) => chartTimeGrid(end.subtract(span), end);

    for (final (hours, step, emphasis) in [
      (1, 10, 30),
      (2, 10, 30),
      (3, 30, null),
      (6, 30, null),
      (7, 120, null),
      (24, 120, null),
    ]) {
      test('$hours h: every $step minutes', () {
        final grid = over(Duration(hours: hours));
        expect(grid.step, Duration(minutes: step));
        expect(grid.emphasis?.inMinutes, emphasis);
        expect(grid.marks, isEmpty);
      });
    }

    test('two days: noon and midnight', () {
      expect(over(const Duration(hours: 48)).marks, [
        DateTime(2026, 8, 22, 12),
        DateTime(2026, 8, 23),
        DateTime(2026, 8, 23, 12),
        DateTime(2026, 8, 24),
      ]);
    });

    test('a week: every midnight, by the clock of the wall also where a day '
        'of it is 23 or 25 hours long', () {
      // In UTC no day is; with TZ=Europe/Berlin two of the year are.
      var day = DateTime(2026);
      final changes = <DateTime>[DateTime(2026, 8, 20)];
      while (day.year == 2026) {
        final next = DateTime(day.year, day.month, day.day + 1);
        if (next.difference(day) != const Duration(hours: 24)) changes.add(day);
        day = next;
      }
      for (final change in changes) {
        final till = DateTime(change.year, change.month, change.day + 3, 9);
        final marks = chartTimeGrid(
          till.subtract(const Duration(days: 7)),
          till,
        ).marks;
        expect(marks, hasLength(7), reason: '$change');
        expect(marks.map((mark) => mark.hour), everyElement(0));
      }
    });
  });

  /// The owner asked to read the level off the colour. fl_chart stretches a
  /// gradient over the box of the piece it paints, so the stops are placed
  /// from that piece's own range: a threshold above the range never shows, one
  /// inside it is a hard edge at its place, and a flat line is one colour.
  group('colour by load', () {
    const bands = LoadBands(retain: 75, trigger: 85);
    const calm = Colors.green;
    const warm = Colors.orange;
    const hot = Colors.red;
    ({Color? color, Gradient? gradient}) banded(double low, double high) =>
        MetricChart.banded(
          low: low,
          high: high,
          bands: bands,
          calm: calm,
          warm: warm,
          hot: hot,
        );

    test('the whole axis puts the edges at the thresholds', () {
      final gradient = banded(0, 100).gradient as LinearGradient;
      expect(gradient.stops, [0, 0.75, 0.75, 0.85, 0.85, 1]);
      expect(gradient.colors, [calm, calm, warm, warm, hot, hot]);
      expect(gradient.begin, Alignment.bottomCenter);
      expect(gradient.end, Alignment.topCenter);
    });

    test('a range that never reaches the thresholds stays calm', () {
      final gradient = banded(20, 60).gradient as LinearGradient;
      expect(gradient.stops, [0, 1, 1, 1, 1, 1]);
    });

    test('a range across one threshold puts the edge where it falls', () {
      final gradient = banded(80, 90).gradient as LinearGradient;
      expect(gradient.stops, [0, 0, 0, 0.5, 0.5, 1]);
    });

    test('a flat line is one colour, by the level it sits at', () {
      expect(banded(50, 50).color, calm);
      expect(banded(80, 80).color, warm);
      expect(banded(90, 90).color, hot);
      expect(banded(90, 90).gradient, isNull);
    });
  });

  /// Labels sit on round times of the owner's clock: a quarter-hour step
  /// across an hour, six hours across a day, and never more than about four.
  test('the label step is a round one that keeps to the labels allowed', () {
    Duration step(Duration span, {int atMost = 5}) =>
        MetricChart.labelInterval(span, atMost: atMost);
    // Five across: an hour on the quarters, a day on six-hour marks.
    expect(step(const Duration(minutes: 30)), const Duration(minutes: 15));
    expect(step(const Duration(hours: 1)), const Duration(minutes: 15));
    expect(step(const Duration(hours: 3)), const Duration(hours: 1));
    expect(step(const Duration(hours: 24)), const Duration(hours: 6));
    expect(step(const Duration(days: 7)), const Duration(hours: 24));
    // The helper's day runs a bucket or two past twenty-four hours, and the
    // owner watched the dashboard flip its marks when it did.
    expect(
      step(const Duration(hours: 24, minutes: 2)),
      const Duration(hours: 6),
    );
    expect(step(const Duration(minutes: 62)), const Duration(minutes: 15));
    // A wider chart may ask for more: eight across puts a day on three hours.
    expect(
      step(const Duration(hours: 24), atMost: 8),
      const Duration(hours: 3),
    );
    expect(
      step(const Duration(hours: 25), atMost: 8),
      const Duration(hours: 3),
    );
  });

  test('the label baseline is the local midnight the window starts on', () {
    final start = DateTime.parse('2026-08-24T08:30:00Z');
    final baseline = DateTime.fromMillisecondsSinceEpoch(
      MetricChart.localMidnightX(start).round(),
    ).toLocal();

    expect(baseline.hour, 0);
    expect(baseline.minute, 0);
    expect(baseline.day, start.toLocal().day);
    expect(baseline.isBefore(start), isTrue);
  });

  /// Memory is drawn as a share of the whole; a machine that says it has none
  /// is drawn at nought rather than dividing by it.
  test('memory is a share of the whole, and nought of nothing', () {
    const gib = 1024 * 1024 * 1024;
    expect(MetricChart.memoryPercent(6 * gib, 16 * gib), 37.5);
    expect(MetricChart.memoryPercent(6 * gib, 0), 0);
    expect(MetricChart.memoryPercent(0, 16 * gib), 0);
  });

  /// A word in a chart's line colour stood 1.4 to 3.1 from the light grounds
  /// (task 506). The owner took the livelier orange and red, short of the 4.5
  /// small text wants, so they are held to what was measured for him; the
  /// dark theme takes the line's own.
  test('the words of a level are read on every light ground', () {
    final scheme = saqlumeTheme.colorScheme;
    for (final (line, bar) in [
      (thermalFairColour, 4.9),
      (MetricChart.warmColour, 3.35),
      (MetricChart.hotColour, 3.7),
    ]) {
      final words = laneWords(line, Brightness.light);
      expect(contrast(words, scheme.surfaceDim), greaterThanOrEqualTo(bar));
      for (final ground in [scheme.surfaceContainerLow, scheme.surface]) {
        expect(contrast(words, ground), greaterThanOrEqualTo(bar + 0.8));
      }
      expect(laneWords(line, Brightness.dark), line);
    }
  });

  /// The thin line of compressed memory breaks where a bucket has no value —
  /// a helper from before the field — rather than dropping to nought.
  /// The strip under a chart says «here I know», and the space between two
  /// buckets that do not touch is time nobody measured — the Mac was asleep, or
  /// the helper was not running. Drawn edge to edge, it claimed the machine had
  /// been watched all night; the owner said so on 2026-09-08.
  group('the stretches a series actually measured', () {
    final start = DateTime.utc(2026, 8, 24, 9);
    final end = DateTime.utc(2026, 8, 24, 10);

    HostSeries hourly(List<int> minutes) => HostSeries(
      bucketSeconds: 60,
      buckets: [
        for (final minute in minutes)
          bucketAt(start.add(Duration(minutes: minute)).toIso8601String(), 10),
      ],
    );

    test('run together while the buckets touch', () {
      final runs = MetricChart.measuredSpans(
        series: hourly([0, 1, 2]),
        start: start,
        end: end,
      );

      expect(runs, hasLength(1));
      expect(runs.single.from, closeTo(0, 0.001));
      expect(runs.single.to, closeTo(3 / 60, 0.001));
    });

    /// The same tolerance the line above breaks on, so the two break together.
    test('and break where they do not', () {
      final runs = MetricChart.measuredSpans(
        series: hourly([0, 1, 30, 31]),
        start: start,
        end: end,
      );

      expect(runs, hasLength(2));
      expect(runs.first.to, closeTo(2 / 60, 0.001));
      expect(runs.last.from, closeTo(30 / 60, 0.001));
    });

    /// Nothing measured is no strip at all, rather than a strip of full width
    /// saying nothing happened.
    test('and are none at all when nothing was measured', () {
      expect(
        MetricChart.measuredSpans(
          series: const HostSeries(bucketSeconds: 60, buckets: []),
          start: start,
          end: end,
        ),
        isEmpty,
      );
    });
  });

  test('a line breaks where a bucket has no value to give', () {
    final series = HostSeries(
      bucketSeconds: 300,
      buckets: [
        bucketAt('2026-08-24T08:50:00Z', 10),
        bucketAt('2026-08-24T08:55:00Z', 20),
        bucketAt('2026-08-24T09:00:00Z', 30),
      ],
    );

    final spots = MetricChart.spots(
      series,
      (bucket) =>
          bucket.cpuPercentAverage == 20 ? null : bucket.cpuPercentAverage,
    );

    expect(spots.map((spot) => spot.isNull()), [false, true, false]);
  });

  test('the highest and lowest points skip the breaks', () {
    final series = HostSeries(
      bucketSeconds: 300,
      buckets: [
        bucketAt('2026-08-24T08:50:00Z', 10),
        bucketAt('2026-08-24T09:10:00Z', 40),
      ],
    );
    final spots = MetricChart.spots(
      series,
      (bucket) => bucket.cpuPercentAverage,
    );

    expect(spots.length, 3, reason: 'a break between them');
    expect(MetricChart.highest(spots), 40);
    expect(MetricChart.lowest(spots), 10);
    expect(MetricChart.highest(const []), 0);
    expect(MetricChart.lowest(const []), 0);
  });

  test('keeps the line whole while the buckets follow each other', () {
    final series = HostSeries(
      bucketSeconds: 300,
      buckets: [
        bucketAt('2026-08-24T08:50:00Z', 10),
        bucketAt('2026-08-24T08:55:00Z', 20),
        bucketAt('2026-08-24T09:00:00Z', 30),
      ],
    );

    final spots = MetricChart.spots(
      series,
      (bucket) => bucket.cpuPercentAverage,
    );

    expect(spots.where((spot) => spot.isNull()), isEmpty);
    expect(spots.map((spot) => spot.y), [10, 20, 30]);
  });

  test('breaks the line where the helper was not running', () {
    // The helper stopped for three hours and a half. Joining the two ends
    // would draw a slope nobody measured across the time it was down.
    final series = HostSeries(
      bucketSeconds: 300,
      buckets: [
        bucketAt('2026-08-24T03:30:00Z', 40),
        bucketAt('2026-08-24T03:35:00Z', 45),
        bucketAt('2026-08-24T07:10:00Z', 12),
        bucketAt('2026-08-24T07:15:00Z', 14),
      ],
    );

    final spots = MetricChart.spots(
      series,
      (bucket) => bucket.cpuPercentAverage,
    );

    expect(spots, hasLength(5));
    expect(spots[2].isNull(), isTrue);
    expect(spots.map((spot) => spot.isNull() ? null : spot.y).toList(), [
      40,
      45,
      null,
      12,
      14,
    ]);
  });

  test('a single missing bucket is already a break', () {
    final series = HostSeries(
      bucketSeconds: 300,
      buckets: [
        bucketAt('2026-08-24T08:50:00Z', 10),
        bucketAt('2026-08-24T09:00:00Z', 30),
      ],
    );

    final spots = MetricChart.spots(
      series,
      (bucket) => bucket.cpuPercentAverage,
    );

    expect(spots.map((spot) => spot.isNull()), [false, true, false]);
  });

  test('does not break on the jitter between raw samples', () {
    // The fallback series is raw samples at five seconds, and they arrive a
    // little late. A break there would turn a working helper into a dotted
    // line.
    final series = HostSeries(
      bucketSeconds: 5,
      buckets: [
        bucketAt('2026-08-24T09:00:00Z', 10),
        bucketAt('2026-08-24T09:00:06Z', 11),
        bucketAt('2026-08-24T09:00:13Z', 12),
      ],
    );

    final spots = MetricChart.spots(
      series,
      (bucket) => bucket.cpuPercentAverage,
    );

    expect(spots.where((spot) => spot.isNull()), isEmpty);
  });

  /// The memory chart is coloured by what the kernel thought of the machine's
  /// memory, not by how much of it was in use: no share of memory opens an
  /// incident at any value, and the pressure opens all of them. So the colour
  /// runs along time, with hard edges — a fade between two states would show a
  /// third that never happened.
  group('the memory chart is coloured by pressure', () {
    HostSeriesBucket bucket(int minute, MemoryPressureLevel pressure) =>
        HostSeriesBucket(
          start: DateTime.utc(2026, 8, 24, 9).add(Duration(minutes: minute)),
          sampleCount: 1,
          cpuPercentAverage: 5,
          cpuPercentPeak: 5,
          memoryUsedBytesAverage: 8 * 1024 * 1024 * 1024,
          memoryUsedBytesPeak: 8 * 1024 * 1024 * 1024,
          swapDeltaBytes: 0,
          memoryPressure: pressure,
        );

    test('one stretch per state, and a quiet day is one colour', () {
      final calm = MetricChart.overTime(
        series: [
          bucket(0, MemoryPressureLevel.normal),
          bucket(1, MemoryPressureLevel.normal),
        ],
        start: DateTime.utc(2026, 8, 24, 9),
        end: DateTime.utc(2026, 8, 24, 9, 2),
        colourOf: (bucket) => switch (bucket.memoryPressure) {
          MemoryPressureLevel.critical => MetricChart.hotColour,
          MemoryPressureLevel.warning => MetricChart.warmColour,
          _ => const Color(0xFF00FF00),
        },
      );

      expect(
        calm.gradient,
        isNull,
        reason: 'nothing changed, so nothing fades',
      );
      expect(calm.color, const Color(0xFF00FF00));

      final pressed = MetricChart.overTime(
        series: [
          bucket(0, MemoryPressureLevel.normal),
          bucket(1, MemoryPressureLevel.warning),
          bucket(2, MemoryPressureLevel.critical),
          bucket(3, MemoryPressureLevel.critical),
        ],
        start: DateTime.utc(2026, 8, 24, 9),
        end: DateTime.utc(2026, 8, 24, 9, 4),
        colourOf: (bucket) => switch (bucket.memoryPressure) {
          MemoryPressureLevel.critical => MetricChart.hotColour,
          MemoryPressureLevel.warning => MetricChart.warmColour,
          _ => const Color(0xFF00FF00),
        },
      );

      final gradient = pressed.gradient! as LinearGradient;
      expect(gradient.begin, Alignment.centerLeft);
      expect(gradient.colors.first, const Color(0xFF00FF00));
      expect(gradient.colors.last, MetricChart.hotColour);
      // Hard edges: every colour appears twice in a row, at the same stop as
      // the one before it ends.
      expect(gradient.stops![1], gradient.stops![2]);
      expect(gradient.stops!.first, 0);
      expect(gradient.stops!.last, 1);
      // The two critical buckets are one stretch, not two.
      expect(
        gradient.colors.where((c) => c == MetricChart.hotColour).length,
        2,
      );
    });

    test('a bucket from a helper too old to say is drawn as calm', () {
      final unknown = MetricChart.overTime(
        series: [bucket(0, MemoryPressureLevel.unknown)],
        start: DateTime.utc(2026, 8, 24, 9),
        end: DateTime.utc(2026, 8, 24, 9, 1),
        colourOf: (bucket) => switch (bucket.memoryPressure) {
          MemoryPressureLevel.critical => MetricChart.hotColour,
          MemoryPressureLevel.warning => MetricChart.warmColour,
          _ => const Color(0xFF00FF00),
        },
      );

      expect(unknown.color, const Color(0xFF00FF00));
    });
  });

  final chartEnd = DateTime.utc(2026, 8, 24, 10);
  final chartSeries = HostSeries(
    bucketSeconds: 300,
    buckets: [
      bucketAt('2026-08-24T09:50:00Z', 10),
      bucketAt('2026-08-24T09:55:00Z', 20),
    ],
  );

  /// The strip of incidents lives inside the chart now, in the room kept under
  /// the floor. Inside rather than under the block, by the owner's word
  /// (2026-09-08): under the very readings it is about, on their own axis.
  testWidgets('the strip is drawn inside the chart, below its floor', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: localizationDelegates,
        home: Scaffold(
          body: SizedBox(
            width: 400,
            child: MetricChart(
              series: chartSeries,
              now: chartEnd,
              height: 120,
              showValueLabels: false,
              ribbon: IncidentRibbon(
                incidents: const [],
                rules: ChartRules.processor,
                series: chartSeries,
                now: chartEnd,
              ),
            ),
          ),
        ),
      ),
    );

    final chart = tester.getRect(find.byType(MetricChart));
    final strip = tester.getRect(find.byKey(const Key('incident-ribbon')));

    expect(strip.top, greaterThan(chart.top));
    expect(strip.bottom, lessThan(chart.bottom));
    expect(strip.height, MetricChart.ribbonHeight);
    // Below the readings: the floor of the plot is above the strip, and the
    // clock below it.
    expect(
      strip.top - chart.top,
      greaterThan((chart.height - chartTimeInset(null)) * 0.7),
      reason: 'the strip is standing among the readings rather than under them',
    );
  });

  /// A chart with no strip keeps its whole height for the readings: a band under
  /// the floor of an empty chart would be a chart drawn short for no reason.
  testWidgets('a chart with no strip keeps all of its floor', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: localizationDelegates,
        home: Scaffold(
          body: SizedBox(
            width: 400,
            child: MetricChart(
              series: chartSeries,
              now: chartEnd,
              height: 120,
              showValueLabels: false,
            ),
          ),
        ),
      ),
    );

    expect(find.byKey(const Key('incident-ribbon')), findsNothing);
  });
}
