import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/formatting.dart';
import '../../core/model/host_sample.dart';
import '../../core/model/host_series.dart';
import '../../core/model/rule_catalogue.dart';
import '../../l10n/app_localizations.dart';
import '../section_page.dart';
import 'chart_cursor.dart';
import 'chart_time_axis.dart';

/// Processor use over as much of the recent past as saqlume actually has.
///
/// The span is taken from the buckets unless the series says where it begins
/// ([HostSeries.from]). The helper thins a day into five-minute buckets, but a
/// helper that started an hour ago has an hour of them, and that hour drawn a
/// day wide would be the one lie a chart must not tell.
class MetricChart extends StatelessWidget {
  /// Processor use: the average of each bucket as the line, its peak as the
  /// band, coloured by the load rule's bands.
  const MetricChart({
    super.key,
    required this.series,
    required this.now,
    this.height = 180,
    this.showValueLabels = true,
    this.showTimeLabels = true,
    this.bands = LoadBands.fallback,
    this.labelsAcross = 5,
    this.timeLabelStep,
    this.emphasizedTimeStep,
    this.timeGridStep = const Duration(hours: 1),
    this.timeMarks = const [],
    this.labelFontSize,
    this.ribbon,
    this.floorRoom = defaultFloorRoom,
  }) : secondColour = coolColour,
       valueLabel = null,
       pressure = null,
       average = cpuAverage,
       peak = cpuPeak,
       secondAverage = null;

  /// Memory in use, as a share of all the machine has, coloured by how hard the
  /// machine was being pressed for it.
  ///
  /// The height says how much and the colour says whether it mattered, which is
  /// the division the processor chart already reads by. The colour cannot come
  /// from the height here: a share of memory in use opens no incident at any
  /// value, and the kernel's own three levels open all of them. So the colour
  /// runs along time instead of up the axis.
  MetricChart.memory({
    super.key,
    required this.series,
    required this.now,
    required int totalBytes,
    this.height = 180,
    this.showValueLabels = true,
    this.showTimeLabels = true,
    this.labelsAcross = 5,
    this.timeLabelStep,
    this.emphasizedTimeStep,
    this.timeGridStep = const Duration(hours: 1),
    this.timeMarks = const [],
    this.labelFontSize,
    this.secondColour = coolColour,
    this.ribbon,
    this.floorRoom = defaultFloorRoom,
  }) : valueLabel = ((value, words) => formatBytesOnScale(
         words,
         (value / 100 * totalBytes).round(),
         totalBytes,
       )),
       bands = null,
       average = ((bucket) =>
           memoryPercent(bucket.memoryUsedBytesAverage, totalBytes)),
       peak = ((bucket) =>
           memoryPercent(bucket.memoryUsedBytesPeak, totalBytes)),
       secondAverage = ((bucket) =>
           switch (bucket.memoryCompressedBytesAverage) {
             final bytes? => memoryPercent(bytes, totalBytes),
             null => null,
           }),
       pressure = memoryPressure;

  /// What the machine was going through at each moment, when the colour is to
  /// say that rather than the height. Nothing on a chart coloured by its own
  /// thresholds.
  final MemoryPressureLevel Function(HostSeriesBucket bucket)? pressure;

  /// What the numbers up the side say, when they say something other than the
  /// share they are drawn as. The memory chart is drawn as a share of the
  /// machine and labelled in bytes, by the owner's word: the share is what
  /// makes two readings comparable, and the bytes are what he reads.
  final String Function(double value, AppLocalizations words)? valueLabel;

  /// What the line and the band are of, per bucket, in percent.
  final double Function(HostSeriesBucket bucket) average;
  final double Function(HostSeriesBucket bucket) peak;

  /// A second reading, drawn as one line in [secondColour]: compressed memory
  /// under the memory in use, by the owner's word. None for a chart with one
  /// reading. A bucket with no value breaks the line rather than drawing a
  /// nought: a helper from before the field says nothing, not zero.
  ///
  /// A line and no band, unlike the first reading. A band of its own was
  /// painted over the band below it and made mud of both wherever the kernel
  /// was pressing hardest, and the peak it showed is a hair from the average:
  /// compression moves slowly.
  final double? Function(HostSeriesBucket bucket)? secondAverage;

  static double cpuAverage(HostSeriesBucket bucket) => bucket.cpuPercentAverage;

  /// What the memory chart is coloured by, per bucket: the kernel's pressure.
  /// Stated once so the value the panel writes beside the chart's name is
  /// coloured by the very thing the line is.
  static MemoryPressureLevel memoryPressure(HostSeriesBucket bucket) =>
      bucket.memoryPressure;
  static double cpuPeak(HostSeriesBucket bucket) => bucket.cpuPercentPeak;

  /// Bytes as a share of the whole, in percent; nothing of nothing is nought
  /// rather than a division by zero.
  static double memoryPercent(int bytes, int totalBytes) =>
      totalBytes <= 0 ? 0 : bytes / totalBytes * 100;

  /// How many clock labels the width has room for. Five: an hour on the
  /// quarters, a day on six-hour marks. The dashboard had eight while its
  /// chart ran the full width, and went back to five when memory took half.
  final int labelsAcross;

  /// A fixed clock step, or the interval chosen for the visible span.
  final Duration? timeLabelStep;

  /// Round local-time grid marks drawn with stronger contrast.
  final Duration? emphasizedTimeStep;

  /// Maximum spacing of vertical lines, independent of clock labels.
  final Duration timeGridStep;

  /// The vertical lines in place of those of [timeGridStep], where there are
  /// any ([ChartTimeGrid.marks]).
  final List<DateTime> timeMarks;

  final HostSeries series;
  final DateTime now;

  /// Where the line changes colour: green below the load rule's «stays open»
  /// threshold, orange between, red above «opens». The owner asked to read the
  /// level off the colour rather than off the axis. Nothing for a chart with
  /// no rule to colour by, which is drawn in one colour.
  final LoadBands? bands;

  /// The colour of load that wants looking at, the same warm orange the panel
  /// marks an unseen wait with.
  static const Color warmColour = Color(0xFFFF8C1A);

  /// The strip of incidents, drawn inside the chart in the room below the floor
  /// rather than under the whole block.
  ///
  /// By the owner's word (2026-09-08). It used to stand below the clock, where
  /// it cost the block its own line and stood so far from the drawing that the
  /// eye had to carry a time across two gaps to match them. Below the floor it
  /// is under the very readings it is about, on their own axis, and the block is
  /// shorter by the line it no longer needs.
  final Widget? ribbon;

  /// How much axis is kept below zero for that strip, in the axis's own units:
  /// the level the strip is drawn at, read as a negative percentage.
  ///
  /// A quarter of the readings' range in the panel and a tenth in the window,
  /// both by the owner's word (2026-09-08). It is a share of the range but the
  /// eye reads it as a distance, and the window draws the same range three
  /// times taller — a quarter there put the strip so far under the readings
  /// that it stopped belonging to them.
  ///
  /// Nothing when there is no strip: a chart with an empty band under it would
  /// be a chart drawn short for no reason.
  final double floorRoom;

  /// What the panel keeps, and what a chart is given when nobody says.
  static const double defaultFloorRoom = 25;

  double get _floorRoom => ribbon == null ? 0 : floorRoom;

  /// How tall the chart is drawn.
  ///
  /// A number rather than «as tall as the parent»: the chart reserves room for
  /// its axes, and a box shorter than it asks for is clipped without complaint —
  /// which looks like a chart rather than like a mistake.
  final double height;

  /// Whether the left axis names its percentages.
  ///
  /// The compact panel answers «is the machine busy», not «by how much», and
  /// the colour now says the level; the grid lines stay, so the shape is still
  /// read against a scale.
  final bool showValueLabels;

  /// Whether the bottom axis names its clock times.
  ///
  /// The panel shows them too, by the owner's word: without a clock an hour
  /// and a day look the same. The edge labels are pulled inside the chart
  /// rather than cut off at it.
  final bool showTimeLabels;

  /// How big the writing around the chart is — the clock under it and the
  /// numbers up its side. Null is the theme's own small label, which is what
  /// every window but the panel wants.
  ///
  /// The panel draws this chart in half the height the dashboard gives it, and
  /// a label sized for the dashboard would take a third of what is left.
  final double? labelFontSize;

  /// The size the theme writes a small label in — see [chartThemeLabelFontSize],
  /// where it lives with the rest of the axis's measurements.
  static const double themeLabelFontSize = chartThemeLabelFontSize;

  /// How far the plot starts from the left edge of the chart, which is the
  /// room the numbers up the side take. Stated here rather than at both call
  /// sites so that the ribbon below the chart stands under the drawing and not
  /// under the numbers.
  static double valueInset(bool labelledInBytes) => labelledInBytes ? 52 : 40;

  /// The width of the numbers up the side on a chart that shows them, and
  /// nothing on one that does not.
  double leftInset([TextScaler scaler = TextScaler.noScaling]) =>
      showValueLabels
      ? valueInset(valueLabel != null) * chartLabelGrowth(labelFontSize, scaler)
      : 0;

  /// The colour of the second reading — compressed memory.
  ///
  /// A field rather than a constant so that the mock can draw the same chart
  /// in each colour under consideration; every window passes the default.
  final Color secondColour;

  /// What that default is: a cool colour, because the three warm ones are
  /// taken. Calm is the scheme's green, warning is orange and critical is red,
  /// so a second reading in any of them would be read as a level it is not —
  /// and the dark green it used to be was the calm colour again, a shade
  /// darker, which is why the owner could not see it.
  static const Color coolColour = Color(0xFF3D6BE5);

  /// The colour of load the rule would open an incident on. Not the scheme's
  /// error colour: in the dark theme that is a pale pink, and the owner read
  /// it as no colour at all.
  static const Color hotColour = Color(0xFFE5342B);

  /// [warmColour] for a word, a number or a small sign on a [ground] of the
  /// theme. The line's own orange stands 1.7 from the light status bar and
  /// 1.8 from a block of the light panel: there a deeper one, 3.4 and 3.8.
  /// Small text wants 4.5; the owner chose the livelier pair of the two shown
  /// knowing it (2026-12-26). The lines and their fills keep [warmColour]
  /// (task 506).
  static Color warmWords(Brightness ground) =>
      ground == Brightness.dark ? warmColour : const Color(0xFFB85800);

  /// [hotColour] for a word, a number or a small sign on a [ground] of the
  /// theme: 3.1 from the light status bar, so there the red of the blocks'
  /// palette, 3.7, of the owner's pair too (task 506).
  static Color hotWords(Brightness ground) =>
      ground == Brightness.dark ? hotColour : const Color(0xFFD0271E);

  /// Where the drawing begins: where the series does, or at the oldest bucket
  /// the helper sent. The ribbon under the chart is laid out against the same
  /// two moments, so they are stated once.
  static DateTime? windowStart(HostSeries series) =>
      series.buckets.isEmpty ? null : series.from ?? series.buckets.first.start;

  /// The span the chart covers, which the caller states above it.
  static Duration span(HostSeries series, DateTime now) {
    if (series.buckets.isEmpty) return Duration.zero;
    final span = now.toUtc().difference(series.buckets.first.start);
    return span.isNegative ? Duration.zero : span;
  }

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final words = AppLocalizations.of(context)!;
    if (series.buckets.isEmpty) {
      return SizedBox(
        height: height,
        child: EmptySectionNote(words.chartNoSamples),
      );
    }
    final theme = Theme.of(context);
    final end = now.toUtc();
    final start = windowStart(series)!;
    final width = (end.millisecondsSinceEpoch - start.millisecondsSinceEpoch)
        .toDouble();
    final peaks = spots(series, peak);
    final averages = spots(series, average);
    final secondAverage = this.secondAverage;
    final secondAverages = secondAverage == null
        ? null
        : spots(series, secondAverage);
    final calm = theme.colorScheme.primary;
    final bands = this.bands;
    // fl_chart stretches a gradient over the box of what it paints — the line's
    // own extent, the area from the line's top to the floor — not over the
    // axis. So the stops are worked out per piece, from that piece's range.
    // The band under the peak is fainter for calm load than for the two levels
    // that want looking at.
    // Along time the line's extent is from its first point to its last, and
    // the chart may begin days before it.
    final firstPoint = series.buckets.first.start;
    final lastPoint = series.buckets.last.start;
    final pressure = this.pressure;
    final band = pressure != null
        ? overTime(
            series: series.buckets,
            start: firstPoint,
            end: lastPoint,
            colourOf: (bucket) => _pressed(
              pressure(bucket),
              calm: calm.withValues(alpha: 0.14),
              warm: warmColour.withValues(alpha: 0.3),
              hot: hotColour.withValues(alpha: 0.34),
            ),
          )
        : bands == null
        ? (color: calm.withValues(alpha: 0.14), gradient: null)
        : banded(
            low: 0,
            high: highest(peaks),
            bands: bands,
            calm: calm.withValues(alpha: 0.14),
            warm: warmColour.withValues(alpha: 0.3),
            hot: hotColour.withValues(alpha: 0.34),
          );
    final line = pressure != null
        ? overTime(
            series: series.buckets,
            start: firstPoint,
            end: lastPoint,
            colourOf: (bucket) => _pressed(pressure(bucket), calm: calm),
          )
        : bands == null
        ? (color: calm, gradient: null)
        : banded(
            low: lowest(averages),
            high: highest(averages),
            bands: bands,
            calm: calm,
            warm: warmColour,
            hot: hotColour,
          );
    final chart = LineChart(
      // Not animated: fl_chart tweens between the old and the new data, and
      // between two gradients with different stops the frames in between
      // were a flash of orange at every refresh.
      duration: Duration.zero,
      _data(
        scaler: scaler,
        theme: theme,
        words: words,
        start: start,
        end: end,
        width: width,
        peaks: peaks,
        averages: averages,
        secondAverages: secondAverages,
        band: band,
        line: line,
      ),
    );
    final ribbon = this.ribbon;
    return SizedBox(
      height: height,
      child: ChartCursor(
        start: start,
        end: end,
        insets: EdgeInsets.only(
          left: leftInset(scaler),
          bottom: _clockRoom(scaler),
        ),
        valuesAt: (at) {
          final mean = chartLineValueAt(averages, at);
          if (mean == null) return const [];
          String label(double value) =>
              valueLabel?.call(value, words) ?? formatMachineCPU(value);
          final high = chartLineValueAt(peaks, at);
          final compressed = secondAverages == null
              ? null
              : chartLineValueAt(secondAverages, at);
          return [
            words.chartHoverAverage(label(mean)),
            if (high != null) words.chartHoverPeak(label(high)),
            if (compressed != null)
              words.chartHoverCompressed(label(compressed)),
          ];
        },
        child: ribbon == null
            ? chart
            : Stack(
                children: [
                  chart,
                  // On the floor of the axis, which is the level the room below
                  // zero was opened for: the strip sits at minus twenty-five, by
                  // the owner's word (2026-09-08). Hung from the bottom of the
                  // plot rather than measured down from the top, so the whole of
                  // its thickness is inside the drawing — a line centred on the
                  // last row of pixels would lose half of itself to the edge.
                  Positioned(
                    left: leftInset(scaler),
                    right: 0,
                    bottom: _clockRoom(scaler),
                    height: ribbonHeight,
                    child: ribbon,
                  ),
                ],
              ),
      ),
    );
  }

  LineChartData _data({
    required TextScaler scaler,
    required ThemeData theme,
    required AppLocalizations words,
    required DateTime start,
    required DateTime end,
    required double width,
    required List<FlSpot> peaks,
    required List<FlSpot> averages,
    required List<FlSpot>? secondAverages,
    required ({Color? color, Gradient? gradient}) band,
    required ({Color? color, Gradient? gradient}) line,
  }) {
    final labelStep =
        timeLabelStep ??
        labelInterval(end.difference(start), atMost: labelsAcross);
    return LineChartData(
      minX: start.millisecondsSinceEpoch.toDouble(),
      maxX: end.millisecondsSinceEpoch.toDouble(),
      // The clock labels sit on the round times of the owner's clock: fl_chart
      // places titles at multiples of the interval from its baseline, and the
      // baseline is the local midnight the window starts on, so a quarter-hour
      // step lands on :00, :15, :30 and :45 and a six-hour one on 00:00, 06:00,
      // 12:00, 18:00 — by the owner's word. With the baseline at the epoch
      // they fell wherever the epoch put them.
      baselineX: localMidnightX(start),
      // Room under the floor for the strip of incidents, and none when there is
      // no strip. The readings never go there: what is drawn below zero is
      // saqlume's own word about them, not a value they took.
      minY: -_floorRoom,
      // A point above the ceiling, by the owner's word (2026-09-08), so that the
      // ceiling itself can be seen. The grid draws a line every 25, and the one
      // at 100 fell exactly on the top edge, where fl_chart clips it — so the
      // chart showed three lines and a blank where full load is. His earlier
      // word, that nothing should be drawn at the top, was about a line drawn
      // *above* the readings; this is the reading's own limit.
      maxY: ceiling + 1,
      clipData: const FlClipData.all(),
      lineTouchData: const LineTouchData(enabled: false),
      gridData: FlGridData(
        horizontalInterval: 25,
        // Nothing ruled below the floor: a grid line there would read as a
        // reading of minus twenty-five, and the band is not part of the scale.
        getDrawingHorizontalLine: (value) => FlLine(
          color: value < 0
              ? Colors.transparent
              : theme.colorScheme.outlineVariant,
          strokeWidth: 1,
        ),
        // Finer lines share the labels' local-midnight baseline.
        drawVerticalLine: timeMarks.isEmpty,
        verticalInterval: (timeGridStep < labelStep ? timeGridStep : labelStep)
            .inMilliseconds
            .toDouble(),
        getDrawingVerticalLine: (value) => chartTimeGridLine(
          theme: theme,
          value: value,
          start: start,
          emphasisStep: emphasizedTimeStep,
        ),
      ),
      extraLinesData: ExtraLinesData(
        extraLinesOnTop: false,
        verticalLines: chartTimeMarks(theme, timeMarks),
      ),
      borderData: FlBorderData(show: false),
      titlesData: FlTitlesData(
        topTitles: const AxisTitles(),
        rightTitles: const AxisTitles(),
        leftTitles: AxisTitles(
          sideTitles: SideTitles(
            showTitles: showValueLabels,
            interval: 25,
            // Wider for a number with a unit after it than for a percentage:
            // «32 GB» does not fit where «75%» does.
            reservedSize: leftInset(scaler),
            // The axis is drawn a point above the ceiling so the grid line at
            // the ceiling is not clipped, and that point brought a second
            // number with it: fl_chart labels the maximum as well as every step
            // of the interval, so 100 and 101 arrived a pixel apart and read as
            // one smudged number. This drops the axis's own, and the ceiling
            // keeps its label.
            maxIncluded: false,
            // And nothing named below it, for the same reason.
            getTitlesWidget: (value, _) => value < 0
                ? const SizedBox.shrink()
                : Text(
                    valueLabel?.call(value, words) ?? '${value.round()}%',
                    style: _labelStyle(theme),
                  ),
          ),
        ),
        bottomTitles: chartTimeTitles(
          theme: theme,
          words: words,
          show: showTimeLabels,
          labelFontSize: labelFontSize,
          scaler: scaler,
          labelStep: labelStep,
          width: width,
        ),
      ),
      lineBarsData: [
        // The peak first, as a band under everything: what the machine
        // touched inside each bucket, which an average of five minutes
        // would otherwise flatten away.
        LineChartBarData(
          spots: peaks,
          isCurved: false,
          barWidth: 0,
          color: theme.colorScheme.primary.withValues(alpha: 0.28),
          dotData: const FlDotData(show: false),
          belowBarData: BarAreaData(
            show: true,
            color: band.color,
            gradient: band.gradient,
            // Cut at the floor, or the pale band under the peak would flood the
            // room kept for the strip and the strip would be drawn on top of a
            // reading it is not part of.
            applyCutOffY: true,
            cutOffY: 0,
          ),
        ),
        LineChartBarData(
          spots: averages,
          isCurved: false,
          barWidth: lineWidth,
          color: line.color,
          gradient: line.gradient,
          dotData: const FlDotData(show: false),
        ),
        // The second reading is a line and nothing else, by the owner's word.
        // It used to carry a band of its own like the first, and that band was
        // painted over the one below it: in the stretches where the kernel was
        // pressing hardest — the stretches the chart exists for — a fifth of
        // blue over orange made mud of both. What the band said, the peak of
        // compressed memory inside five minutes, is a hair from its average
        // anyway: compression moves slowly.
        if (secondAverages != null &&
            secondAverages.any((spot) => !spot.isNull()))
          LineChartBarData(
            spots: secondAverages,
            isCurved: false,
            barWidth: lineWidth,
            color: secondColour,
            dotData: const FlDotData(show: false),
          ),
      ],
    );
  }

  /// The most a reading can be: full load, all of the memory. The axis is drawn
  /// a point above it so that the grid line there is not clipped by the top
  /// edge — see `maxY`.
  static const double ceiling = 100;

  /// How thick the strip of incidents is drawn.
  ///
  /// A reading's own thickness, by the owner's word (2026-09-08): it is another
  /// line on the same drawing, and a bar four points thick read as a different
  /// kind of thing standing under the same axis.
  static const double ribbonHeight = lineWidth;

  /// The room under the plot that the clock takes, and nothing when the chart
  /// carries no clock.
  double _clockRoom(TextScaler scaler) =>
      showTimeLabels ? chartTimeInset(labelFontSize, scaler) : 0;

  /// The stretches of the window the series actually measured, as shares of its
  /// width, in the order they happened.
  ///
  /// A bucket is a measurement, and the space between two that do not touch is
  /// time nobody measured — the Mac was asleep, or the helper was not running.
  /// The line above already breaks there; a strip below it drawn from edge to
  /// edge said the opposite, and the owner read it as a claim that the machine
  /// had been watched all night (2026-09-08).
  ///
  /// The same tolerance the line breaks on, so the two break together: half a
  /// bucket of slack, because stored buckets land exactly one width apart and
  /// the raw samples of the fallback series arrive a little late.
  static List<({double from, double to})> measuredSpans({
    required HostSeries series,
    required DateTime start,
    required DateTime end,
  }) {
    final span = end.difference(start).inMilliseconds;
    if (span <= 0) return const [];
    final width = Duration(seconds: series.bucketSeconds).inMilliseconds;
    final tolerance = series.bucketSeconds * 1500;
    double at(DateTime moment) =>
        (moment.difference(start).inMilliseconds / span).clamp(0.0, 1.0);
    final runs = <({double from, double to})>[];
    HostSeriesBucket? previous;
    for (final bucket in series.buckets) {
      final touches =
          previous != null &&
          bucket.start.difference(previous.start).inMilliseconds <= tolerance;
      final to = at(bucket.start.add(Duration(milliseconds: width)));
      if (touches && runs.isNotEmpty) {
        runs[runs.length - 1] = (from: runs.last.from, to: to);
      } else {
        runs.add((from: at(bucket.start), to: to));
      }
      previous = bucket;
    }
    return runs;
  }

  /// How thick a reading is drawn.
  ///
  /// Thinner than the two points it was, by the owner's word (2026-09-08), in
  /// the panel and in the window both. The shape is what these lines are for,
  /// and a thick line states a value it does not have: a bucket is five minutes
  /// wide and the stroke was two points of certainty across it.
  static const double lineWidth = 1.5;

  /// How close to the chart's edge a clock label may stand and still be
  /// written — see [chartEdgeRoomAtThemeSize].
  static const double edgeRoom = chartEdgeRoomAtThemeSize;

  /// The writing around the chart, at the size this chart was asked for.
  TextStyle? _labelStyle(ThemeData theme) =>
      chartLabelStyle(theme, labelFontSize);

  /// The step between clock labels for a window this long — see
  /// [chartLabelInterval].
  static Duration labelInterval(Duration span, {int atMost = 5}) =>
      chartLabelInterval(span, atMost: atMost);

  /// Midnight, by the owner's clock, of the day the window starts on, as a
  /// chart x — see [chartLocalMidnightX].
  static double localMidnightX(DateTime start) => chartLocalMidnightX(start);

  /// A colour for a range of values, or a gradient across it, banded by the
  /// load rule: calm below «stays open», warm between, hot above «opens».
  ///
  /// The gradient runs from [low] at the bottom to [high] at the top, which is
  /// the box fl_chart will stretch it over; each threshold becomes a hard stop
  /// at its place in that range, and one outside the range never shows. A
  /// range with no height is one colour, chosen by the level it sits at.
  static ({Color? color, Gradient? gradient}) banded({
    required double low,
    required double high,
    required LoadBands bands,
    required Color calm,
    required Color warm,
    required Color hot,
  }) {
    if (high - low < 1e-6) {
      return (
        color: _banded(high, bands, calm: calm, warm: warm, hot: hot),
        gradient: null,
      );
    }
    double stop(double value) => ((value - low) / (high - low)).clamp(0.0, 1.0);
    final retain = stop(bands.retain);
    final trigger = stop(bands.trigger);
    return (
      color: null,
      gradient: LinearGradient(
        begin: Alignment.bottomCenter,
        end: Alignment.topCenter,
        colors: [calm, calm, warm, warm, hot, hot],
        stops: [0, retain, retain, trigger, trigger, 1],
      ),
    );
  }

  /// The colour of [value] by the load rule's bands: calm below «stays open»,
  /// warm between, hot above «opens».
  static Color _banded(
    double value,
    LoadBands bands, {
    required Color calm,
    Color warm = warmColour,
    Color hot = hotColour,
  }) => value > bands.trigger
      ? hot
      : value > bands.retain
      ? warm
      : calm;

  /// The colour of the machine's load [value] by the load rule's [bands], as
  /// the processor's line is drawn at that height: what the window's status
  /// bar writes its load in.
  static Color loadColour(
    double value,
    LoadBands bands, {
    required Color calm,
    required Brightness ground,
  }) => _banded(
    value,
    bands,
    calm: calm,
    warm: warmWords(ground),
    hot: hotWords(ground),
  );

  /// The colour of a budget used [percent] — a Claude limit, a session's
  /// context: [calm] under 75, from 75 the processor's orange and from 90
  /// its red, «серый до 75 %, оранжевый с 75 %, красный с 90 %» (the design
  /// the owner took on 2026-12-03).
  ///
  /// [percent] is the whole number shown, rounded once by the caller: 74.6
  /// is said `75%`, and a `75%` in grey would contradict itself.
  static Color usedColour(
    double percent, {
    required Color calm,
    required Brightness ground,
  }) => percent >= 90
      ? hotWords(ground)
      : percent >= 75
      ? warmWords(ground)
      : calm;

  /// The colour of the kernel's memory pressure [level], as the memory
  /// chart draws its line at it: what the window's status bar writes the
  /// memory in use in.
  static Color pressureColour(
    MemoryPressureLevel? level, {
    required Color calm,
    required Brightness ground,
  }) => _pressed(
    level,
    calm: calm,
    warm: warmWords(ground),
    hot: hotWords(ground),
  );

  /// The colour of the kernel's memory pressure [level]: calm unless it says
  /// warning or critical.
  static Color _pressed(
    MemoryPressureLevel? level, {
    required Color calm,
    Color warm = warmColour,
    Color hot = hotColour,
  }) => switch (level) {
    MemoryPressureLevel.critical => hot,
    MemoryPressureLevel.warning => warm,
    _ => calm,
  };

  /// The colour the line is drawn in at [last], its right end, by the same rules
  /// [banded] and [overTime] draw the whole of it by: the memory chart's by
  /// [pressure] in the last bucket, the processor's by its average there
  /// against [bands], and [calm] for a chart coloured by neither or with
  /// nothing measured. What the panel writes a chart's value in, so the number
  /// beside the name reads as the line's own; on a light [ground] in the words'
  /// deeper shades ([warmWords], [hotWords]).
  static Color endColour({
    required HostSeriesBucket? last,
    required Color calm,
    required Brightness ground,
    LoadBands? bands,
    MemoryPressureLevel? Function(HostSeriesBucket bucket)? pressure,
  }) {
    if (last == null) return calm;
    if (pressure != null) {
      return pressureColour(pressure(last), calm: calm, ground: ground);
    }
    if (bands != null) {
      return loadColour(cpuAverage(last), bands, calm: calm, ground: ground);
    }
    return calm;
  }

  /// A gradient along time rather than up the axis: each stretch of the chart
  /// takes the colour of what the machine was going through then.
  ///
  /// Hard edges rather than a blend, and for the same reason the value bands
  /// have them: a colour that fades between two states says a third one was
  /// happening in between, and none was. A run of buckets in one colour is one
  /// pair of stops, so a quiet day is two colours and not seven hundred.
  static ({Color? color, Gradient? gradient}) overTime({
    required List<HostSeriesBucket> series,
    required DateTime start,
    required DateTime end,
    required Color Function(HostSeriesBucket bucket) colourOf,
  }) {
    final span = end.millisecondsSinceEpoch - start.millisecondsSinceEpoch;
    if (series.isEmpty || span <= 0) {
      return (
        color: series.isEmpty ? null : colourOf(series.first),
        gradient: null,
      );
    }
    double at(DateTime moment) =>
        ((moment.millisecondsSinceEpoch - start.millisecondsSinceEpoch) / span)
            .clamp(0.0, 1.0);
    final colors = <Color>[];
    final stops = <double>[];
    for (final (index, bucket) in series.indexed) {
      final colour = colourOf(bucket);
      if (colors.isNotEmpty && colors.last == colour) continue;
      final from = index == 0 ? 0.0 : at(bucket.start);
      if (colors.isNotEmpty) {
        colors.add(colors.last);
        stops.add(from);
      }
      colors.add(colour);
      stops.add(from);
    }
    if (colors.length == 1) return (color: colors.single, gradient: null);
    colors.add(colors.last);
    stops.add(1);
    return (
      color: null,
      gradient: LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: colors,
        stops: stops,
      ),
    );
  }

  /// The highest value among the points, ignoring the breaks; nothing at all
  /// reads as the floor.
  static double highest(List<FlSpot> spots) => spots
      .where((spot) => !spot.isNull())
      .fold(0, (best, spot) => spot.y > best ? spot.y : best);

  static double lowest(List<FlSpot> spots) {
    final real = spots.where((spot) => !spot.isNull());
    if (real.isEmpty) return 0;
    return real.fold(100, (best, spot) => spot.y < best ? spot.y : best);
  }

  /// The points of one line, with a break wherever the helper was not running
  /// — and wherever it ran but had no value to give.
  ///
  /// A missing bucket is not a low reading: nothing was measured then. Joining
  /// the two ends would draw a slope across the outage — the one thing on this
  /// chart that never happened. `FlSpot.nullSpot` is what splits the line and
  /// the band under it into separate pieces.
  static List<FlSpot> spots(
    HostSeries series,
    double? Function(HostSeriesBucket bucket) value,
  ) {
    // Half a bucket of slack: stored buckets land exactly one width apart, and
    // the raw samples of the fallback series arrive a little late.
    final tolerance = series.bucketSeconds * 1500;
    final spots = <FlSpot>[];
    HostSeriesBucket? previous;
    for (final bucket in series.buckets) {
      if (previous != null &&
          bucket.start.difference(previous.start).inMilliseconds > tolerance) {
        spots.add(FlSpot.nullSpot);
      }
      spots.add(switch (value(bucket)) {
        final y? => FlSpot(
          bucket.start.millisecondsSinceEpoch.toDouble(),
          y.clamp(0, 100).toDouble(),
        ),
        null => FlSpot.nullSpot,
      });
      previous = bucket;
    }
    return spots;
  }
}
