import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/model/host_series.dart';
import '../../l10n/app_localizations.dart';
import '../section_page.dart';
import 'chart_cursor.dart';
import 'chart_time_axis.dart';
import 'metric_chart.dart';
import 'state_points.dart';

/// One row of the chart: a state that steps between a few known values, drawn
/// as a line that holds and jumps rather than as a curve.
///
/// The colours arrive resolved rather than as a function of the theme: two of
/// the four come from the scheme, and a lane that reached for a theme would have
/// to be built where one is, which is not where the states are decided.
class StateLane {
  const StateLane({
    required this.name,
    required this.colours,
    required this.stepOf,
    this.points,
    this.stepLabels,
    this.colourOf,
    this.colourPriority,
  });

  /// What the lane is called, written on the drawing itself.
  final String name;

  /// One colour per step, from the bottom of the lane up. Its length is how
  /// many steps the lane has.
  final List<Color> colours;

  /// Which step the machine stood on during this bucket.
  final int? Function(HostSeriesBucket bucket) stepOf;

  /// Exact transitions when the state comes from events rather than samples.
  final List<StatePoint>? points;

  /// Localized names in step order, for values under the pointer.
  final List<String>? stepLabels;

  /// A joint observation may change colour without moving this lane.
  final Color Function(HostSeriesBucket)? colourOf;

  /// Colours ordered from least to most significant, independently of height.
  /// Defaults to step order when higher steps also mean higher severity.
  final List<Color>? colourPriority;

  int get steps => colours.length;

  /// The word for the step the lane stands on at [last], or without it at the end of [series], and the
  /// colour it is drawn in there: what the panel says beside a stepped chart's
  /// name. The last known step when the lane comes from [points]; the last
  /// bucket's otherwise. Nothing when the lane has no words or the step is
  /// unknown.
  ({String text, Color colour})? now(
    HostSeries series, {
    HostSeriesBucket? last,
  }) {
    final labels = stepLabels;
    if (labels == null) return null;
    final int? step;
    final Color? colour;
    if (points case final points?) {
      final last = points.where((point) => point.step != null).lastOrNull;
      step = last?.step;
      colour = last?.colour;
    } else {
      final end = last ?? series.buckets.lastOrNull;
      step = end == null ? null : stepOf(end);
      colour = end == null ? null : colourOf?.call(end);
    }
    if (step == null) return null;
    final index = step.clamp(0, steps - 1);
    return (text: labels[index], colour: colour ?? colours[index]);
  }
}

/// The machine's stepped states over the window the charts above cover.
///
/// A chart rather than the strips it replaces, by the owner's word (2026-09-08).
/// A strip could say when a state held but never which state: every level had to
/// be read into one of three colours, and «what the machine was doing» came out
/// as «whether it was worth marking». A line that steps says both at once — the
/// height is the level and the colour repeats it, so the shape carries at a
/// glance and the colour answers when the glance stops.
///
/// It stands on the same axis as [MetricChart] and is drawn with the same
/// pieces: the same window, the same clock underneath, the same break wherever
/// the helper measured nothing. A bad stretch is meant to be read against the
/// load that went with it, and two charts on two axes cannot be.
class StateChart extends StatelessWidget {
  const StateChart({
    super.key,
    required this.series,
    required this.now,
    required this.lanes,
    required this.height,
    this.labelFontSize,
    this.showTimeLabels = true,
    this.showLaneNames = true,
    this.uniformSteps = false,
    this.labelsAcross = 5,
    this.timeLabelStep,
    this.emphasizedTimeStep,
    this.timeGridStep = const Duration(hours: 1),
    this.timeMarks = const [],
  });

  final HostSeries series;
  final DateTime now;

  /// The rows, top first. Two of them here; the geometry below does not care
  /// how many.
  final List<StateLane> lanes;

  final double height;
  final double? labelFontSize;
  final bool showTimeLabels;
  final bool showLaneNames;

  /// One evenly spaced scale across all lanes, without an extra divider.
  final bool uniformSteps;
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

  /// The room left between two lanes, in the axis's own units.
  ///
  /// Wide enough for the divider to read as a border between two drawings
  /// rather than as a grid line inside one, and no wider: what the gap takes,
  /// the steps lose.
  static const double laneGap = 10;

  /// The room left inside a lane above its top step and below its bottom one.
  ///
  /// Without it the lowest step sits on the divider and the highest touches the
  /// lane above, and a line at either end reads as clipped rather than as a
  /// state.
  static const double stepMargin = 6;

  /// The whole axis, which nothing labels: the numbers up the side of a value
  /// chart mean something, and a state's step number would mean nothing at all.
  static const double _span = 100;

  /// All the height the lanes have to share, once the gaps between them are
  /// taken out.
  double get _usable => _span - laneGap * (lanes.length - 1);

  /// How many steps there are in the whole chart, which is what the lanes
  /// divide the height by.
  int get _allSteps => lanes.fold(0, (total, lane) => total + lane.steps);

  /// How tall lane [index] is, in axis units: its share of the height is its
  /// share of the steps.
  ///
  /// Not an equal split, by the owner's word (2026-09-08). A lane of two steps
  /// given as much room as a lane of four spends half of it on the space
  /// between two lines that never move, while the four-step lane crams its
  /// levels together — the room goes where the levels are.
  double _laneSpan(int index) =>
      _usable * lanes[index].steps / (_allSteps == 0 ? 1 : _allSteps);

  /// The bottom of lane [index]: everything below it, plus the gaps between.
  double _laneBottom(int index) {
    var bottom = 0.0;
    for (var below = lanes.length - 1; below > index; below -= 1) {
      bottom += _laneSpan(below) + laneGap;
    }
    return bottom;
  }

  /// Where step [step] of a lane with [steps] steps is drawn.
  ///
  /// A lane of one step would divide by nothing; it is drawn on its own floor,
  /// which is where a state that never changes belongs.
  double stepValue({
    required int index,
    required int steps,
    required int step,
  }) {
    if (uniformSteps) {
      final offset = lanes
          .skip(index + 1)
          .fold(0, (sum, lane) => sum + lane.steps);
      return stepMargin +
          (_span - 2 * stepMargin) *
              (offset + step.clamp(0, steps - 1)) /
              (_allSteps <= 1 ? 1 : _allSteps - 1);
    }
    final bottom = _laneBottom(index) + stepMargin;
    if (steps <= 1) return bottom;
    final usable = _laneSpan(index) - stepMargin * 2;
    return bottom + usable * (step.clamp(0, steps - 1) / (steps - 1));
  }

  List<StatePoint> _points(StateLane lane) =>
      lane.points ??
      sampledStatePoints(
        series: series,
        now: now,
        stepOf: lane.stepOf,
        colourOf: lane.colourOf,
      );

  /// Solid paths keep a vertical transition out of a gradient boundary.
  /// Grouping by colour bounds the number of paths by the number of states.
  List<LineChartBarData> _laneLines(int index, StateLane lane) {
    final byColour = <Color, List<FlSpot>>{};
    final priority = lane.colourPriority ?? lane.colours;
    Color colour(StatePoint point) =>
        point.colour ?? lane.colours[point.step!.clamp(0, lane.steps - 1)];
    FlSpot spot(DateTime at, int step) => FlSpot(
      at.millisecondsSinceEpoch.toDouble(),
      stepValue(index: index, steps: lane.steps, step: step),
    );
    void segment(Color colour, FlSpot from, FlSpot to) {
      if (from == to) return;
      final spots = byColour.putIfAbsent(colour, () => []);
      if (spots.isEmpty || spots.last != from) {
        if (spots.isNotEmpty) spots.add(FlSpot.nullSpot);
        spots.add(from);
      }
      spots.add(to);
    }

    StatePoint? previous;
    for (final point in _points(lane)) {
      final before = previous;
      previous = point;
      if (before?.step == null || point.step == null) continue;
      final oldColour = colour(before!);
      final newColour = colour(point);
      final corner = spot(point.at, before.step!);
      segment(oldColour, spot(before.at, before.step!), corner);
      if (before.step != point.step) {
        final transitionColour =
            priority.indexOf(oldColour) > priority.indexOf(newColour)
            ? oldColour
            : newColour;
        segment(transitionColour, corner, spot(point.at, point.step!));
      }
    }
    // Draw the more significant strokes last, including their shared corners.
    final colours = byColour.keys.toList()
      ..sort((a, b) => priority.indexOf(a).compareTo(priority.indexOf(b)));
    return [
      for (final colour in colours)
        LineChartBarData(
          spots: byColour[colour]!,
          isCurved: false,
          barWidth: MetricChart.lineWidth,
          color: colour,
          dotData: const FlDotData(show: false),
          belowBarData: BarAreaData(show: false),
        ),
    ];
  }

  /// How tall a lane's name is drawn, so it can be centred on the lane rather
  /// than hung from its middle. A line of writing at the size this chart asks
  /// for, which is what [_LaneName] lays out.
  double _nameHeight(TextScaler scaler) =>
      scaler.scale(labelFontSize ?? chartThemeLabelFontSize) + 2;

  /// The line between lane [index] and the lane above it: halfway across the
  /// gap the two of them leave between their bands.
  ///
  /// Measured down from the lane above, not up from this one: the gap belongs
  /// to the pair, and taking it from the wrong end of the pair put the divider
  /// five units below the floor of the chart, where it was clipped and looked
  /// like a divider nobody had drawn.
  @visibleForTesting
  double dividerValue(int index) => _laneBottom(index - 1) - laneGap / 2;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    if (series.buckets.isEmpty) {
      return SizedBox(
        height: height,
        child: EmptySectionNote(words.chartNoSamples),
      );
    }
    final end = now.toUtc();
    final start = MetricChart.windowStart(series)!;
    final width = (end.millisecondsSinceEpoch - start.millisecondsSinceEpoch)
        .toDouble();
    final labelStep =
        timeLabelStep ??
        chartLabelInterval(end.difference(start), atMost: labelsAcross);
    final plotHeight = height - chartTimeInset(labelFontSize, scaler);
    final pointsForHover = [for (final lane in lanes) _points(lane)];
    return SizedBox(
      height: height,
      child: ChartCursor(
        start: start,
        end: end,
        insets: EdgeInsets.only(
          bottom: showTimeLabels ? chartTimeInset(labelFontSize, scaler) : 0,
        ),
        valuesAt: (at) {
          final values = <String>[];
          for (final (index, lane) in lanes.indexed) {
            int? step;
            for (final point in pointsForHover[index]) {
              if (point.at.isAfter(at)) break;
              step = point.step;
            }
            if (step != null) {
              values.add(
                words.chartHoverState(
                  lane.name,
                  lane.stepLabels?[step] ?? words.chartStateUnknown,
                ),
              );
            }
          }
          return values;
        },
        child: Stack(
          children: [
            LineChart(
              // A state changes at its measured time. Animation would invent
              // intermediate levels and blend states the machine never held.
              duration: Duration.zero,
              _data(
                scaler: scaler,
                theme: theme,
                words: words,
                start: start,
                end: end,
                width: width,
                labelStep: labelStep,
              ),
            ),
            if (showLaneNames)
              for (final (index, lane) in lanes.indexed)
                Positioned(
                  left: 0,
                  // The middle of the lane, which is the one height inside it that
                  // no step is drawn at: a lane of two steps is empty there by
                  // construction, and a lane of four is empty there whenever the
                  // machine is not exactly halfway up its own scale. The name has
                  // to stand on the drawing — see [_LaneName] — so it stands where
                  // the drawing is least often.
                  top:
                      (1 -
                              (_laneBottom(index) + _laneSpan(index) / 2) /
                                  _span) *
                          plotHeight -
                      _nameHeight(scaler) / 2,
                  child: _LaneName(name: lane.name, fontSize: labelFontSize),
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
    required Duration labelStep,
  }) => LineChartData(
    minX: start.millisecondsSinceEpoch.toDouble(),
    maxX: end.millisecondsSinceEpoch.toDouble(),
    baselineX: chartLocalMidnightX(start),
    minY: 0,
    maxY: _span,
    clipData: const FlClipData.all(),
    lineTouchData: const LineTouchData(enabled: false),
    gridData: FlGridData(
      // Level guides are placed explicitly below, at the actual step heights.
      drawHorizontalLine: false,
      // The same local clock grid as the metric charts.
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
      horizontalLines: [
        for (final (index, lane) in lanes.indexed)
          for (var step = 0; step < lane.steps; step++)
            HorizontalLine(
              y: stepValue(index: index, steps: lane.steps, step: step),
              color: theme.colorScheme.outlineVariant,
              strokeWidth: 1,
            ),
        for (var index = 1; !uniformSteps && index < lanes.length; index += 1)
          HorizontalLine(
            y: dividerValue(index),
            color: theme.colorScheme.outlineVariant,
            strokeWidth: 1,
          ),
      ],
    ),
    borderData: FlBorderData(show: false),
    titlesData: FlTitlesData(
      topTitles: const AxisTitles(),
      rightTitles: const AxisTitles(),
      leftTitles: const AxisTitles(),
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
      for (final (index, lane) in lanes.indexed) ..._laneLines(index, lane),
    ],
  );
}

/// The name of a lane, written on the drawing rather than beside it.
///
/// On the drawing because the room beside it is the room the chart is aligned
/// by: the two charts above stand on the same axis with no numbers up their
/// side, and a column of names here would push this one's time out of step with
/// theirs.
///
/// On its own patch of the panel's own colour, because a line can pass behind
/// it. Without that the name and the state it names cross each other exactly
/// when the state is worth reading.
///
/// The patch is not quite opaque, by the owner's word (2026-09-08): a line
/// crossing behind the name should still be followed through it. Three quarters
/// is where a line stays visible and the writing stays writing — below that the
/// name is read against whatever colour happens to pass under it, which is the
/// one thing a label must not do.
class _LaneName extends StatelessWidget {
  const _LaneName({required this.name, required this.fontSize});

  final String name;
  final double? fontSize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ColoredBox(
      color: theme.colorScheme.surface.withValues(alpha: 0.75),
      child: Padding(
        padding: const EdgeInsets.only(right: 3),
        child: Text(
          name,
          maxLines: 1,
          style: chartLabelStyle(
            theme,
            fontSize,
          )?.copyWith(color: theme.colorScheme.onSurfaceVariant, height: 1),
        ),
      ),
    );
  }
}
