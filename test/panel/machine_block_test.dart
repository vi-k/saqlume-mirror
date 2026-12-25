import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/core/model/host_sample.dart';
import 'package:saqlume/core/model/host_series.dart';
import 'package:saqlume/core/model/incident.dart';
import 'package:saqlume/panel/blocks/machine_block.dart';
import 'package:saqlume/shared/charts/machine_lanes.dart';
import 'package:saqlume/shared/charts/metric_chart.dart';
import 'package:saqlume/shared/charts/state_chart.dart';

/// The machine's states as a chart: which step each state stands on, where the
/// lanes sit against each other, and what the block says about a window nothing
/// was measured in.
void main() {
  final start = DateTime.utc(2026, 9, 8, 0);
  final end = DateTime.utc(2026, 9, 8, 1);

  HostSeriesBucket bucketAt(
    int minutes, {
    ThermalLevel thermal = ThermalLevel.nominal,
    MemoryPressureLevel pressure = MemoryPressureLevel.unknown,
    bool lidHeld = false,
    bool lidClosed = false,
    bool? hasNameService,
  }) => HostSeriesBucket(
    start: start.add(Duration(minutes: minutes)),
    sampleCount: 1,
    cpuPercentAverage: 10,
    cpuPercentPeak: 10,
    memoryUsedBytesAverage: 1000,
    memoryUsedBytesPeak: 1000,
    swapDeltaBytes: 0,
    memoryPressure: pressure,
    thermalState: thermal,
    lidHeld: lidHeld,
    lidClosed: lidClosed,
    hasNameService: hasNameService,
  );

  HostSeries seriesOf(List<HostSeriesBucket> buckets) =>
      HostSeries(bucketSeconds: 60, buckets: buckets);

  testWidgets('lid and built-in screen share four levels and only one alarm', (
    tester,
  ) async {
    for (var state = 0; state < 4; state++) {
      final bucket = HostSeriesBucket.fromJson({
        'start': start.toIso8601String(),
        'sample_count': 1,
        'cpu_percent_average': 0,
        'cpu_percent_peak': 0,
        'memory_used_bytes_average': 0,
        'memory_used_bytes_peak': 0,
        'swap_delta_bytes': 0,
        'lid_display_state': state,
      });
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: localizationDelegates,
          home: Scaffold(
            body: MachineStateBlock(
              kind: MachineChartKind.lid,
              series: HostSeries(bucketSeconds: 60, buckets: [bucket]),
              now: start.add(const Duration(seconds: 60)),
            ),
          ),
        ),
      );
      final chart = tester.widget<LineChart>(find.byType(LineChart));
      final lines = chart.data.lineBarsData;
      expect(lines, hasLength(2));
      final grid =
          chart.data.extraLinesData.horizontalLines
              .map((line) => line.y)
              .toList()
            ..sort();
      expect(grid, hasLength(4));
      expect(grid[1] - grid[0], closeTo(grid[2] - grid[1], 0.0001));
      expect(grid[2] - grid[1], closeTo(grid[3] - grid[2], 0.0001));
      expect(lines[0].spots.first.y, grid[state >= 2 ? 2 : 3]);
      expect(lines[1].spots.first.y, grid[state.isOdd ? 1 : 0]);
      final green = Theme.of(tester.element(find.byType(MachineStateBlock)))
          .colorScheme
          .primary;
      for (final line in lines) {
        final colors = line.gradient?.colors ?? [line.color!];
        expect(colors.where((color) => color.a != 0).toSet(), {
          state == 3 ? MetricChart.hotColour : green,
        });
      }
    }
  });

  for (final kind in [
    MachineChartKind.thermal,
    MachineChartKind.network,
    MachineChartKind.lid,
    MachineChartKind.swap,
  ]) {
    testWidgets(
      '${kind.name} transitions use the more significant solid colour in both directions',
      (tester) async {
        final buckets = [
          for (final (minute, thermal, network, joint) in [
            (0, 'nominal', true, 1),
            (1, 'critical', false, 3),
            (2, 'nominal', true, 1),
          ])
            HostSeriesBucket.fromJson({
              'start': start.add(Duration(minutes: minute)).toIso8601String(),
              'sample_count': 1,
              'cpu_percent_average': 0,
              'cpu_percent_peak': 0,
              'memory_used_bytes_average': 0,
              'memory_used_bytes_peak': 0,
              'swap_delta_bytes': 0,
              'thermal_state': thermal,
              'has_name_service': network,
              'lid_display_state': joint,
            }),
        ];
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: localizationDelegates,
            home: Scaffold(
              body: MachineStateBlock(
                kind: kind,
                incidents: [
                  Incident(
                    id: 'swap-test',
                    ruleId: 'swap_growth',
                    severityName: 'critical',
                    status: IncidentStatus.recovered,
                    message: '',
                    openedMessage: '',
                    openedAt: start.add(const Duration(minutes: 1)),
                    closedAt: start.add(const Duration(minutes: 2)),
                  ),
                ],
                series: HostSeries(bucketSeconds: 60, buckets: buckets),
                now: start.add(const Duration(minutes: 3)),
              ),
            ),
          ),
        );
        final bars = tester
            .widget<LineChart>(find.byType(LineChart))
            .data
            .lineBarsData;
        final verticals = <(double, Color?)>[];
        for (final bar in bars) {
          expect(
            bar.gradient,
            isNull,
            reason: 'a vertical stroke must not straddle a gradient boundary',
          );
          for (var i = 1; i < bar.spots.length; i++) {
            final before = bar.spots[i - 1];
            final after = bar.spots[i];
            if (before.isNull() || after.isNull()) continue;
            if (before.x == after.x && before.y != after.y) {
              verticals.add((after.x, bar.color));
            }
          }
        }
        expect(verticals, hasLength(2));
        expect(
          verticals.map((v) => v.$1),
          unorderedEquals([
            start
                .add(const Duration(minutes: 1))
                .millisecondsSinceEpoch
                .toDouble(),
            start
                .add(const Duration(minutes: 2))
                .millisecondsSinceEpoch
                .toDouble(),
          ]),
        );
        expect(verticals.map((v) => v.$2), everyElement(MetricChart.hotColour));
      },
    );
  }

  /// Four steps, coolest first. The strip this replaced marked only `serious`
  /// and worse; a step says where the machine actually lives, and on this Mac
  /// that is `fair`.
  test('heat steps through all four of the states macOS reports', () {
    expect(thermalStep(bucketAt(0)), 0);
    expect(thermalStep(bucketAt(0, thermal: ThermalLevel.fair)), 1);
    expect(thermalStep(bucketAt(0, thermal: ThermalLevel.serious)), 2);
    expect(thermalStep(bucketAt(0, thermal: ThermalLevel.critical)), 3);
  });

  /// Linux without thermal zones has no reading (task 109): a gap in the
  /// lane, as an unread screen, and no fifth step on a Mac's lane.
  test('heat without a reading is a gap, not a step', () {
    expect(thermalStep(bucketAt(0, thermal: ThermalLevel.unknown)), isNull);
  });

  /// The lid itself, and not saqlume holding it: a bucket where the hold stood
  /// with the lid up is a bucket whose lid was up.
  test('the lid lane follows the lid and not the hold', () {
    expect(lidStep(bucketAt(0, lidClosed: true)), 0);
    expect(lidStep(bucketAt(0)), 1);
    expect(lidStep(bucketAt(0, lidHeld: true)), 1);
  });

  /// The lanes must not overlap, and each must keep its steps inside itself:
  /// a step drawn into the neighbour's band would read as the neighbour's
  /// state, which is the one mistake this chart cannot survive.
  test('each lane keeps its steps inside its own band', () {
    final chart = StateChart(
      series: HostSeries(bucketSeconds: 60, buckets: []),
      lanes: [
        StateLane(
          name: 'top',
          colours: [Colors.grey, Colors.green],
          stepOf: _zero,
        ),
        StateLane(
          name: 'bottom',
          colours: [Colors.blue, Colors.red],
          stepOf: _zero,
        ),
      ],
      height: 60,
      now: _never,
    );

    final topLow = chart.stepValue(index: 0, steps: 2, step: 0);
    final topHigh = chart.stepValue(index: 0, steps: 2, step: 1);
    final bottomLow = chart.stepValue(index: 1, steps: 2, step: 0);
    final bottomHigh = chart.stepValue(index: 1, steps: 2, step: 1);

    // Up the axis: within a lane a higher step is drawn higher.
    expect(topHigh, greaterThan(topLow));
    expect(bottomHigh, greaterThan(bottomLow));
    // And the whole of the top lane stands above the whole of the bottom one.
    expect(topLow, greaterThan(bottomHigh));
    // Nothing touches the floor or the ceiling of the chart.
    expect(bottomLow, greaterThan(0));
    expect(topHigh, lessThan(100));
  });

  /// The divider is the border between two lanes, and a border below the floor
  /// is a border nobody sees: it was drawn five units under the chart before
  /// this case existed.
  test('the divider falls between the two lanes', () {
    final chart = StateChart(
      series: const HostSeries(bucketSeconds: 60, buckets: []),
      lanes: [
        StateLane(
          name: 'top',
          colours: const [Colors.grey, Colors.green],
          stepOf: _zero,
        ),
        StateLane(
          name: 'bottom',
          colours: const [Colors.blue, Colors.red],
          stepOf: _zero,
        ),
      ],
      height: 60,
      now: _never,
    );

    final divider = chart.dividerValue(1);

    expect(divider, lessThan(chart.stepValue(index: 0, steps: 2, step: 0)));
    expect(divider, greaterThan(chart.stepValue(index: 1, steps: 2, step: 1)));
    expect(divider, inInclusiveRange(0, 100));
  });

  /// The room goes where the levels are: a lane of four steps is drawn twice
  /// as tall as one of two, so the four are told apart as easily as the two.
  test('a lane with more steps is given more room', () {
    final chart = StateChart(
      series: const HostSeries(bucketSeconds: 60, buckets: []),
      lanes: [
        StateLane(
          name: 'heat',
          colours: const [Colors.grey, Colors.green, Colors.orange, Colors.red],
          stepOf: _zero,
        ),
        StateLane(
          name: 'lid',
          colours: const [Colors.amber, Colors.blue],
          stepOf: _zero,
        ),
      ],
      height: 60,
      now: _never,
    );

    final heat =
        chart.stepValue(index: 0, steps: 4, step: 3) -
        chart.stepValue(index: 0, steps: 4, step: 0);
    final lid =
        chart.stepValue(index: 1, steps: 2, step: 1) -
        chart.stepValue(index: 1, steps: 2, step: 0);

    expect(heat, greaterThan(lid));
    // And the lanes still do not overlap.
    expect(
      chart.stepValue(index: 0, steps: 4, step: 0),
      greaterThan(chart.stepValue(index: 1, steps: 2, step: 1)),
    );
  });

  /// A step is the level, so four of them must be four different heights: a
  /// lane that folded two states onto one line would say the machine had not
  /// changed when it had.
  test('four steps stand at four heights', () {
    final chart = StateChart(
      series: HostSeries(bucketSeconds: 60, buckets: []),
      lanes: [
        StateLane(
          name: 'heat',
          colours: [Colors.grey, Colors.green, Colors.orange, Colors.red],
          stepOf: _zero,
        ),
      ],
      height: 60,
      now: _never,
    );

    final heights = [
      for (var step = 0; step < 4; step += 1)
        chart.stepValue(index: 0, steps: 4, step: step),
    ];

    expect(heights.toSet(), hasLength(4));
    expect(heights, orderedEquals([...heights]..sort()));
  });

  /// Two lanes, and memory pressure is not one of them: the memory chart above
  /// already colours its own band by exactly that.
  testWidgets('a state block names only its own chart', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: localizationDelegates,
        home: Scaffold(
          body: SizedBox(
            width: 280,
            child: MachineStateBlock(
              kind: MachineChartKind.thermal,
              series: seriesOf([
                bucketAt(0, thermal: ThermalLevel.serious),
                bucketAt(1, lidClosed: true),
              ]),
              now: end,
            ),
          ),
        ),
      ),
    );

    expect(find.text('Heat'), findsOneWidget);
    expect(find.text('Lid'), findsNothing);
    expect(find.text('Pressure'), findsNothing);
    expect(find.byKey(const Key('thermal-chart')), findsOneWidget);
  });

  testWidgets('late network measurements keep their colour on the time axis', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: localizationDelegates,
        home: Scaffold(
          body: MachineStateBlock(
            kind: MachineChartKind.network,
            series: HostSeries(
              bucketSeconds: 1800,
              buckets: [bucketAt(0), bucketAt(30, hasNameService: true)],
            ),
            now: end,
          ),
        ),
      ),
    );
    final line = tester
        .widget<LineChart>(find.byType(LineChart))
        .data
        .lineBarsData
        .single;
    // Unknown history occupies the first half; the known line keeps its colour
    // across the entire measured half without extending back into the gap.
    expect(line.gradient, isNull);
    expect(
      line.spots.first.x,
      start.add(const Duration(minutes: 30)).millisecondsSinceEpoch.toDouble(),
    );
    expect(line.spots.last.x, end.millisecondsSinceEpoch.toDouble());
    expect(
      line.color,
      Theme.of(tester.element(find.byType(MachineStateBlock)))
          .colorScheme
          .primary,
    );
  });

  /// A block with no history says so in words rather than drawing two empty
  /// lanes, which would read as a machine that was well for an hour nobody
  /// measured.
  testWidgets('an empty series says nothing has been measured', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: localizationDelegates,
        home: Scaffold(
          body: SizedBox(
            width: 280,
            child: MachineStateBlock(
              kind: MachineChartKind.thermal,
              series: seriesOf(const []),
              now: end,
            ),
          ),
        ),
      ),
    );

    expect(find.text('Nothing measured yet'), findsOneWidget);
    expect(find.text('Heat'), findsOneWidget);
  });

  /// The owner's word of 2026-11-06: «напротив названия графика — с правой
  /// стороны — текущее значение. тем же цветом, что и линия графика». A
  /// stepped chart's value is the word for the state it stands in now, in the
  /// colour its lane is drawn in there.
  testWidgets('a stepped chart says its state in its lane\'s colour', (
    tester,
  ) async {
    Color primary() =>
        Theme.of(tester.element(find.byType(MachineStateBlock)))
            .colorScheme
            .primary;
    for (final (kind, buckets, title, word, colour) in [
      (
        MachineChartKind.network,
        [bucketAt(0, hasNameService: true), bucketAt(1, hasNameService: false)],
        'Network',
        'unavailable',
        MetricChart.hotWords(Brightness.light),
      ),
      (
        MachineChartKind.thermal,
        [bucketAt(0), bucketAt(1, thermal: ThermalLevel.serious)],
        'Heat',
        'serious',
        MetricChart.warmWords(Brightness.light),
      ),
      (
        MachineChartKind.swap,
        [bucketAt(0), bucketAt(1)],
        null,
        'no rapid growth',
        null,
      ),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: localizationDelegates,
          home: Scaffold(
            body: SizedBox(
              width: 280,
              child: MachineStateBlock(
                kind: kind,
                series: seriesOf(buckets),
                now: start.add(const Duration(minutes: 2)),
              ),
            ),
          ),
        ),
      );
      final value = find.text(word);
      expect(value, findsOneWidget, reason: kind.name);
      expect(
        tester.widget<Text>(value).style?.color,
        colour ?? primary(),
        reason: kind.name,
      );
      if (title != null) {
        final name = tester.getRect(find.text(title));
        final said = tester.getRect(value);
        expect(said.left, greaterThan(name.right), reason: kind.name);
        expect(said.center.dy, closeTo(name.center.dy, 1), reason: kind.name);
      }
    }
  });

  /// The owner's word of 2026-11-09: «нет смысла в Крышке и экране писать
  /// "откр" — пользователь никогда не сможет увидеть другого значения», and
  /// on a closed lid with an external display «кому полезно?». Whoever reads
  /// the panel knows where their lid is.
  testWidgets('the lid chart says no state, open or closed', (tester) async {
    for (final closed in [false, true]) {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: localizationDelegates,
          home: Scaffold(
            body: SizedBox(
              width: 280,
              child: MachineStateBlock(
                kind: MachineChartKind.lid,
                series: seriesOf([bucketAt(0), bucketAt(1, lidClosed: closed)]),
                now: start.add(const Duration(minutes: 2)),
              ),
            ),
          ),
        ),
      );
      expect(find.text('Lid and screen'), findsOneWidget);
      expect(find.text('open'), findsNothing, reason: '$closed');
      expect(find.text('closed'), findsNothing, reason: '$closed');
    }
  });

  /// The owner's word: the value stands opposite the name, so the name keeps
  /// a floor — a third of the line, or the whole name when that is shorter.
  /// A state word longer than what is left gives way with an ellipsis; a
  /// number would not.
  testWidgets('a long state word in a half-width chart leaves the name '
      'standing and is cut short itself', (tester) async {
    const width = 128.0;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: localizationDelegates,
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: MachineStateBlock(
                kind: MachineChartKind.swap,
                padding: EdgeInsets.zero,
                series: seriesOf([bucketAt(0), bucketAt(1)]),
                now: start.add(const Duration(minutes: 2)),
              ),
            ),
          ),
        ),
      ),
    );

    final name = tester.renderObject<RenderParagraph>(find.text('Swap'));
    final word = tester.renderObject<RenderParagraph>(
      find.text('no rapid growth'),
    );
    final painter = TextPainter(
      text: TextSpan(text: 'Swap', style: name.text.style),
      textDirection: TextDirection.ltr,
    )..layout();
    final whole = painter.width;
    painter.dispose();
    expect(whole, lessThan(width / 3), reason: 'the floor is the whole name');
    expect(name.size.width, closeTo(whole, 0.5));
    expect(name.didExceedMaxLines, isFalse, reason: 'the name stands whole');
    expect(word.didExceedMaxLines, isTrue, reason: 'the word is cut short');
    expect(
      tester.getRect(find.text('no rapid growth')).left,
      greaterThanOrEqualTo(tester.getRect(find.text('Swap')).right),
    );
  });
}

int _zero(HostSeriesBucket bucket) => 0;

/// A moment the geometry never looks at: the lanes are laid out from the
/// lanes, not from the window.
final DateTime _never = DateTime.utc(2026, 9, 8, 1);
