/// «Over time» of the project page's analytics (task 269): the changes of
/// the period in a numbered list, and a chart a row on one time axis, each
/// change a dashed line with its number on every chart. See «Как менялось»
/// of task 269's `design.md`.
library;

import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../app/formatting.dart';
import '../l10n/app_localizations.dart';
import '../shared/whole_commands.dart' show wholeCommands;
import '../shared/window_measure.dart';
import 'tracker_analytics.dart';

/// From this width of the page on, the blocks and the charts stand in two
/// columns.
const trackerAnalyticsTwoColumns = 760.0;

/// Fewer cases than this make a hollow point: a share of two says little.
const trackerAnalyticsFewCases = 3;

/// The height of one chart.
const trackerAnalyticsChartHeight = 150.0;

/// The room of the numbers left of a chart and of the dates under it.
const _left = 32.0;
const _bottom = 22.0;

/// How long a step of the rows is.
Duration trackerAnalyticsStepLength(String step) => switch (step) {
  'day' => const Duration(days: 1),
  'month' => const Duration(days: 30),
  _ => const Duration(days: 7),
};

/// Whether the row of [key] is a share, drawn from 0 to 100 %.
bool _isShare(String key) => key != 'first_defects' && key != 'hours';

/// The top of a chart of [highest]: a round number above it, so that its
/// half is round too.
double _top(double highest) {
  if (highest <= 0) return 1;
  final power = math.pow(10, (math.log(highest) / math.ln10).floor());
  for (final step in const [1, 2, 4, 5, 10]) {
    final top = step * power.toDouble();
    if (top >= highest) return top;
  }
  return 10 * power.toDouble();
}

/// The list of changes and the charts, two in a row on a wide page. A
/// point under the pointer is read out over it; a press on it opens its
/// tasks under its chart ([onOpenTask] opens one). «Before and after» of
/// a change counts the numbers from it ([onSince]).
class TrackerAnalyticsCharts extends StatefulWidget {
  const TrackerAnalyticsCharts({
    super.key,
    required this.data,
    required this.onSince,
    this.period,
    this.onOpenTask,
  });

  final TrackerAnalytics data;

  /// The period chosen [data] was counted for: a new count of the same
  /// leaves the point open, though its start has moved on.
  final TrackerAnalyticsAsk? period;
  final ValueChanged<TrackerAnalyticsChange> onSince;
  final ValueChanged<int>? onOpenTask;

  @override
  State<TrackerAnalyticsCharts> createState() => _TrackerAnalyticsChartsState();
}

class _TrackerAnalyticsChartsState extends State<TrackerAnalyticsCharts> {
  /// The point under the pointer and the point pressed, by row and index.
  (String, int)? _hover;
  (String, int)? _open;

  @override
  void didUpdateWidget(TrackerAnalyticsCharts old) {
    super.didUpdateWidget(old);
    // A point of another period is not this one's; a new count of the
    // same period keeps it (review of task 269, finding 12).
    int steps(TrackerAnalytics data) =>
        data.rows.firstOrNull?.points.length ?? 0;
    if (old.period != widget.period ||
        old.data.step != widget.data.step ||
        steps(old.data) != steps(widget.data)) {
      _hover = null;
      _open = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final body = theme.textTheme.bodyMedium;
    final faint = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final data = widget.data;
    final changes = data.changes;
    final dates = DateFormat.MMMd(Localizations.localeOf(context).toString());
    const gap = 12.0;
    return Column(
      key: const Key('tracker-analytics-charts'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  words.trackerAnalyticsChanges,
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 6),
                if (changes.isEmpty)
                  Text(words.trackerAnalyticsNoChanges, style: faint)
                else
                  for (final (index, change) in changes.indexed)
                    Padding(
                      key: Key('tracker-analytics-change-${index + 1}'),
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 24,
                            child: Text(
                              '${index + 1}',
                              style: body?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 72,
                            child: Text(
                              dates.format(change.at.toLocal()),
                              style: faint,
                            ),
                          ),
                          Expanded(
                            child: Text(
                              trackerAnalyticsChangeText(words, data, change),
                              style: body,
                            ),
                          ),
                          TextButton(
                            key: Key('tracker-analytics-since-${index + 1}'),
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            onPressed: acted(
                              const Act(
                                OwnerAction.trackerView,
                                what: ActOf.since,
                              ),
                              () => widget.onSince(change),
                            ),
                            child: Text(words.trackerAnalyticsBeforeAfter),
                          ),
                        ],
                      ),
                    ),
              ],
            ),
          ),
        ),
        const SizedBox(height: gap),
        LayoutBuilder(
          builder: (context, room) {
            final two = room.maxWidth >= trackerAnalyticsTwoColumns;
            final width = two ? (room.maxWidth - gap) / 2 : room.maxWidth;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final row in data.rows)
                  SizedBox(
                    width: width,
                    child: Card(
                      margin: EdgeInsets.zero,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Text(
                                    _rowTitle(words, data, row.key),
                                    style: theme.textTheme.titleSmall,
                                  ),
                                ),
                                if (_now(context, row) case final now?)
                                  Text(
                                    words.trackerAnalyticsNow(now),
                                    key: Key(
                                      'tracker-analytics-now-${row.key}',
                                    ),
                                    style: faint,
                                  ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            _chart(context, words, data, row),
                            _tasks(context, data, row),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  /// The last value of [row], as its chart counts it.
  String? _now(BuildContext context, TrackerAnalyticsRow row) {
    final value = row.points.reversed
        .map((point) => point.value)
        .nonNulls
        .firstOrNull;
    if (value == null) return null;
    if (_isShare(row.key)) return '${(value * 100).round()}';
    return formatDecimal(value);
  }

  Widget _chart(
    BuildContext context,
    AppLocalizations words,
    TrackerAnalytics data,
    TrackerAnalyticsRow row,
  ) {
    final theme = Theme.of(context);
    final colour = theme.colorScheme.primary;
    final faint = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final share = _isShare(row.key);
    double y(double value) => share ? value * 100 : value;
    // A point stands in the middle of its step as counted: the first,
    // cut at the period's start, and the last, to now, are shorter (review
    // of task 269, round 2, finding 2).
    double middle(int place) {
      final start = row.points[place].start.millisecondsSinceEpoch;
      final end = place + 1 < row.points.length
          ? row.points[place + 1].start.millisecondsSinceEpoch
          : data.to.millisecondsSinceEpoch;
      return (start + math.max(end, start)) / 2;
    }

    final spots = [
      for (final (place, point) in row.points.indexed)
        switch (point.value) {
          final value? => FlSpot(middle(place), y(value)),
          null => FlSpot.nullSpot,
        },
    ];
    final starts = row.points.map((point) => point.start).toList();
    final first = data.from ?? (starts.isEmpty ? data.to : starts.first);
    final minX = first.millisecondsSinceEpoch.toDouble();
    final maxX = math.max(data.to.millisecondsSinceEpoch.toDouble(), minX + 1);
    final highest = spots
        .where((spot) => !spot.isNull())
        .fold(0.0, (high, spot) => math.max(high, spot.y));
    final maxY = share ? 100.0 : _top(highest);
    final locale = Localizations.localeOf(context).toString();
    final dates = DateFormat.MMMd(locale);
    final hovered = _hover?.$1 == row.key ? _hover?.$2 : null;
    final line = FlLine(
      color: theme.colorScheme.outlineVariant,
      strokeWidth: 1,
    );
    final measure = WindowMeasure.of(context);
    final chart = LineChart(
      duration: Duration.zero,
      LineChartData(
        minX: minX,
        maxX: maxX,
        minY: 0,
        maxY: maxY,
        // A point on the top or the bottom stays whole: only the sides cut.
        clipData: const FlClipData.horizontal(),
        borderData: FlBorderData(show: false),
        gridData: FlGridData(
          drawVerticalLine: false,
          horizontalInterval: maxY / 2,
          checkToShowHorizontalLine: (_) => true,
          getDrawingHorizontalLine: (_) => line,
        ),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(),
          rightTitles: const AxisTitles(),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: measure(_left),
              interval: maxY / 2,
              getTitlesWidget: (value, meta) => SideTitleWidget(
                meta: meta,
                space: 6,
                child: Text(formatDecimal(value), style: faint),
              ),
            ),
          ),
          bottomTitles: const AxisTitles(),
        ),
        extraLinesData: ExtraLinesData(
          // The grid leaves out its bottom and its top: they are drawn here,
          // so that 0 and the top have their lines as 50 has.
          horizontalLines: [
            for (final at in [0.0, maxY])
              HorizontalLine(
                y: at,
                color: line.color,
                strokeWidth: line.strokeWidth,
              ),
          ],
          verticalLines: [
            for (final change in data.changes)
              if (change.at.millisecondsSinceEpoch >= minX &&
                  change.at.millisecondsSinceEpoch <= maxX)
                VerticalLine(
                  x: change.at.millisecondsSinceEpoch.toDouble(),
                  color: theme.colorScheme.onSurfaceVariant,
                  strokeWidth: 1,
                  dashArray: const [4, 4],
                ),
          ],
        ),
        lineTouchData: LineTouchData(
          handleBuiltInTouches: false,
          touchSpotThreshold: 16,
          touchCallback: (event, response) {
            final spot = response?.lineBarSpots?.firstOrNull;
            final at = spot == null ? null : (row.key, spot.spotIndex);
            if (event is FlTapUpEvent) {
              if (at != null && row.points[at.$2].items.isNotEmpty) {
                setState(() => _open = _open == at ? null : at);
              }
              return;
            }
            final next = event.isInterestedForInteractions ? at : null;
            if (next != _hover && (next != null || _hover?.$1 == row.key)) {
              setState(() => _hover = next);
            }
          },
        ),
        lineBarsData: [
          LineChartBarData(
            spots: spots,
            isCurved: false,
            barWidth: 2,
            color: colour,
            dotData: FlDotData(
              getDotPainter: (spot, _, _, index) {
                final point = row.points[index];
                final few = point.cases < trackerAnalyticsFewCases;
                return FlDotCirclePainter(
                  radius: index == hovered ? 6 : 4,
                  color: few ? theme.colorScheme.surface : colour,
                  strokeWidth: 2,
                  strokeColor: colour,
                );
              },
            ),
          ),
        ],
      ),
    );
    return SizedBox(
      key: Key('tracker-analytics-chart-${row.key}'),
      height: trackerAnalyticsChartHeight,
      // Room over the top line for the changes' numbers.
      child: Padding(
        padding: const EdgeInsets.only(top: 16),
        child: LayoutBuilder(
          builder: (context, room) {
            final left = measure(_left);
            final bottom = measure(_bottom);
            final plot = room.maxWidth - left;
            final high = room.maxHeight - bottom;
            double x(double at) => left + (at - minX) / (maxX - minX) * plot;
            // The point under the pointer, or else the one pressed.
            final shown = hovered ?? (_open?.$1 == row.key ? _open?.$2 : null);
            final point = shown == null || shown >= row.points.length
                ? null
                : row.points[shown];
            final spot = shown == null || shown >= spots.length
                ? null
                : spots[shown];
            return Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  bottom: bottom,
                  child: chart,
                ),
                // Each change's number over its line.
                for (final (index, change) in data.changes.indexed)
                  if (change.at.millisecondsSinceEpoch >= minX &&
                      change.at.millisecondsSinceEpoch <= maxX)
                    Positioned(
                      left: x(change.at.millisecondsSinceEpoch.toDouble()) - 12,
                      width: 24,
                      top: -16,
                      child: Text(
                        '${index + 1}',
                        textAlign: TextAlign.center,
                        style: faint,
                      ),
                    ),
                // The dates under the axis: its ends and two between, the
                // first from the left edge, the last to the right one.
                for (var step = 0; step <= 3; step++)
                  Positioned(
                    left: left,
                    right: 0,
                    bottom: 0,
                    height: bottom - 4,
                    child: Align(
                      alignment: Alignment(-1 + 2 * step / 3, 1),
                      child: Text(
                        dates.format(
                          DateTime.fromMillisecondsSinceEpoch(
                            (minX + (maxX - minX) * step / 3).round(),
                          ),
                        ),
                        style: faint,
                      ),
                    ),
                  ),
                if (point != null && spot != null && !spot.isNull())
                  _tip(
                    context,
                    _pointText(context, words, data, row, point),
                    key: Key('tracker-analytics-point-${row.key}'),
                    x: x(spot.x),
                    y: (1 - spot.y / maxY) * high,
                    room: room.biggest,
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// The words of a point over it at ([x], [y]), kept inside [room].
  Widget _tip(
    BuildContext context,
    String text, {
    required Key key,
    required double x,
    required double y,
    required Size room,
  }) {
    final theme = Theme.of(context);
    final height = WindowMeasure.of(context)(28);
    final top = y - height - 10 >= -14 ? y - height - 10 : y + 12;
    return Positioned(
      left: 0,
      right: 0,
      top: top,
      height: height,
      child: IgnorePointer(
        child: Align(
          // The tip's own point that stands at x: its middle, or its edge
          // at the sides of the chart.
          alignment: Alignment(
            room.width == 0 ? 0 : (2 * x / room.width - 1).clamp(-1.0, 1.0),
            0,
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: theme.colorScheme.inverseSurface,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: Text(
                text,
                key: key,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onInverseSurface,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The tasks of the point pressed.
  Widget _tasks(
    BuildContext context,
    TrackerAnalytics data,
    TrackerAnalyticsRow row,
  ) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    final open = _open?.$1 == row.key ? _open?.$2 : null;
    final openTask = widget.onOpenTask;
    if (open == null || open >= row.points.length) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(
        key: Key('tracker-analytics-point-tasks-${row.key}'),
        spacing: 10,
        runSpacing: 2,
        children: [
          for (final number in row.points[open].items)
            InkWell(
              borderRadius: BorderRadius.circular(4),
              onTap: openTask == null ? null : () => openTask(number),
              child: Text(
                switch (data.titles[number]) {
                  final title? => wholeCommands('#$number $title'),
                  null => '#$number',
                },
                style: small?.copyWith(
                  decoration: openTask == null
                      ? null
                      : TextDecoration.underline,
                ),
              ),
            ),
        ],
      ),
    );
  }

  String _pointText(
    BuildContext context,
    AppLocalizations words,
    TrackerAnalytics data,
    TrackerAnalyticsRow row,
    TrackerAnalyticsPoint point,
  ) {
    final locale = Localizations.localeOf(context).toString();
    final when = words.trackerAnalyticsStep(
      data.step,
      DateFormat.MMMd(locale).format(point.start),
    );
    final value = point.value;
    if (value == null) return words.trackerAnalyticsPointNone(when);
    final said = switch (row.key) {
      'first_defects' => words.trackerAnalyticsPointMean(
        formatDecimal(value),
        words.trackerAnalyticsDefectsOver(point.hits, point.cases),
      ),
      'hours' => words.trackerAnalyticsPointMean(
        formatDuration(words, Duration(minutes: (value * 60).round())),
        words.trackerAnalyticsTimed(point.cases),
      ),
      _ => words.trackerAnalyticsPointMean(
        words.trackerAnalyticsPercent((value * 100).round()),
        words.trackerStagesOf(point.hits, point.cases),
      ),
    };
    return '$when: $said';
  }
}

/// What a change was, in words.
String trackerAnalyticsChangeText(
  AppLocalizations words,
  TrackerAnalytics data,
  TrackerAnalyticsChange change,
) => switch (change.kind) {
  'rule' => words.trackerAnalyticsChangeRule(
    data.stageName(change.stage ?? ''),
    change.what,
  ),
  'bar' => words.trackerAnalyticsChangeBar(change.what),
  final kind => words.trackerAnalyticsChangeModel(
    kind,
    change.was ?? '—',
    change.what,
  ),
};

/// The heading of the chart of row [key].
String _rowTitle(AppLocalizations words, TrackerAnalytics data, String key) {
  if (key.startsWith('gate_first:')) {
    return words.trackerAnalyticsRowGate(
      data.stageName(key.substring('gate_first:'.length)),
    );
  }
  return words.trackerAnalyticsRow(key);
}
