import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/formatting.dart';
import '../../l10n/app_localizations.dart';

/// The clock under a chart, and the measurements the room for it is worked out
/// from.
///
/// Its own file because two charts now stand on the same axis — the readings and
/// the machine's states — and every one of the decisions below was made once,
/// against the owner's own clock and his own window width. A second copy would
/// not be a second implementation for long; it would be the first one, drifting.

/// The size the theme writes a small label in, which is what a chart uses when
/// it is not told otherwise. Named because the room under the axis and the room
/// beside it are both worked out from it.
const double chartThemeLabelFontSize = 11;

/// How close to the chart's edge a clock label may stand and still be written:
/// half a label's width, so it is never cut and never moved.
const double chartEdgeRoomAtThemeSize = 18;

/// Grey labels around a chart, at the size that chart was asked for.
TextStyle? chartLabelStyle(ThemeData theme, double? labelFontSize) =>
    theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      fontSize: labelFontSize,
    );

/// That edge room at the size a chart actually writes in. A smaller label needs
/// less of it, and one that kept the dashboard's room would drop marks the
/// narrow column has the space to show.
double chartEdgeRoom(
  double? labelFontSize, [
  TextScaler scaler = TextScaler.noScaling,
]) =>
    chartEdgeRoomAtThemeSize *
    (labelFontSize ?? chartThemeLabelFontSize) /
    chartThemeLabelFontSize *
    chartLabelGrowth(labelFontSize, scaler);

/// How many times larger than its own size [scaler] draws a label of the
/// chart: the room the labels take beside and under the plot grows as they do.
double chartLabelGrowth(double? labelFontSize, TextScaler scaler) {
  final size = labelFontSize ?? chartThemeLabelFontSize;
  return scaler.scale(size) / size;
}

/// The room under the plot for the clock: a line of that writing, plus the gap
/// [SideTitleWidget] leaves above it. The default is the measured 22 the
/// dashboard has always had, kept exact so its pictures do not move.
double chartTimeInset(
  double? labelFontSize, [
  TextScaler scaler = TextScaler.noScaling,
]) =>
    (labelFontSize == null ? 22 : labelFontSize * 1.45 + 6) *
    chartLabelGrowth(labelFontSize, scaler);

/// The step between clock labels for a window this long: the smallest of a few
/// round steps that keeps the labels to [atMost] across.
Duration chartLabelInterval(Duration span, {int atMost = 5}) {
  const steps = [15, 30, 60, 120, 180, 360, 720];
  for (final minutes in steps) {
    // Rounded, not truncated: the helper's day runs a bucket or two past
    // twenty-four hours, and the count crept over eight by a hundredth as the
    // clock moved — the dashboard flipped from eight marks to four between two
    // snapshots. Half a step of slack either way is what a label count can bear.
    if ((span.inMinutes / minutes).round() <= atMost) {
      return Duration(minutes: minutes);
    }
  }
  return const Duration(hours: 24);
}

/// Midnight, by the owner's clock, of the day the window starts on, as a chart
/// x. Multiples of the label step from here are the round times he reads on his
/// own clock, whatever the zone.
double chartLocalMidnightX(DateTime start) {
  final local = start.toLocal();
  return DateTime(
    local.year,
    local.month,
    local.day,
  ).millisecondsSinceEpoch.toDouble();
}

/// The clock under the plot: the same axis on every chart that carries one.
AxisTitles chartTimeTitles({
  required ThemeData theme,
  required AppLocalizations words,
  required bool show,
  required double? labelFontSize,
  required TextScaler scaler,
  required Duration labelStep,
  required double width,
}) {
  final edgeRoom = chartEdgeRoom(labelFontSize, scaler);
  return AxisTitles(
    sideTitles: SideTitles(
      showTitles: show,
      reservedSize: chartTimeInset(labelFontSize, scaler),
      interval: width <= 0 ? null : labelStep.inMilliseconds.toDouble(),
      // None on the edges, by the owner's word: a label on the edge was cut in
      // half. One near the edge is pulled inside instead, which the owner saw
      // pressed against the panel's right side; with the labels a quarter-hour
      // apart it has room to move.
      minIncluded: false,
      maxIncluded: false,
      getTitlesWidget: (value, meta) {
        // A label too close to the edge is left out rather than pulled inside:
        // moved, it stood under the wrong line. The line itself is the grid's
        // and stays where the time is.
        final nearEdge =
            meta.axisPosition < edgeRoom ||
            meta.parentAxisSize - meta.axisPosition < edgeRoom;
        if (nearEdge) return const SizedBox.shrink();
        return SideTitleWidget(
          meta: meta,
          space: 4,
          child: Text(
            formatClockTime(
              words,
              DateTime.fromMillisecondsSinceEpoch(value.round(), isUtc: true),
            ),
            style: chartLabelStyle(theme, labelFontSize),
          ),
        );
      },
    ),
  );
}

/// The vertical lines of a chart that names no clock times.
typedef ChartTimeGrid = ({
  /// Between two lines, from the local midnight the chart starts on.
  Duration step,

  /// Between two of the stronger ones; null for none.
  Duration? emphasis,

  /// The lines themselves, where no one step gives them; empty where [step]
  /// does.
  List<DateTime> marks,
});

/// The lines for a chart from [start] to [end]: a few round times of the
/// owner's clock, however long it is (task 565).
///
/// Lines half a day or a day apart are found by the calendar and not by a
/// step: a day the clocks change is 23 or 25 hours long, and every line
/// after it would stand an hour off midnight.
ChartTimeGrid chartTimeGrid(DateTime start, DateTime end) {
  final span = end.difference(start);
  ChartTimeGrid every(Duration step, {Duration? emphasis}) =>
      (step: step, emphasis: emphasis, marks: const []);
  if (span <= const Duration(hours: 2)) {
    return every(
      const Duration(minutes: 10),
      emphasis: const Duration(minutes: 30),
    );
  }
  if (span <= const Duration(hours: 6)) {
    return every(const Duration(minutes: 30));
  }
  if (span <= const Duration(hours: 24)) return every(const Duration(hours: 2));
  final hours = span <= const Duration(hours: 72) ? 12 : 24;
  final first = start.toLocal();
  final marks = <DateTime>[];
  for (var index = 0; ; index += 1) {
    final mark = DateTime(first.year, first.month, first.day, index * hours);
    if (!mark.isBefore(end)) break;
    if (mark.isAfter(start)) marks.add(mark);
  }
  return (step: Duration(hours: hours), emphasis: null, marks: marks);
}

/// [marks] as lines of a chart, drawn as [chartTimeGridLine] draws its own.
List<VerticalLine> chartTimeMarks(ThemeData theme, List<DateTime> marks) => [
  for (final mark in marks)
    VerticalLine(
      x: mark.millisecondsSinceEpoch.toDouble(),
      color: theme.colorScheme.outlineVariant,
      strokeWidth: 1,
    ),
];

/// Vertical clock lines, with optional emphasis on round local-time marks.
FlLine chartTimeGridLine({
  required ThemeData theme,
  required double value,
  required DateTime start,
  Duration? emphasisStep,
}) {
  final emphasized =
      emphasisStep != null &&
      (value.round() - chartLocalMidnightX(start).round()) %
              emphasisStep.inMilliseconds ==
          0;
  return FlLine(
    color: emphasized
        ? theme.colorScheme.outline
        : theme.colorScheme.outlineVariant,
    strokeWidth: 1,
  );
}
