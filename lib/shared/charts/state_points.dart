import 'dart:ui' show Color;

import '../../core/model/host_series.dart';
import '../../core/model/incident.dart';
import 'metric_chart.dart';

/// A state beginning at a moment; null breaks the line.
class StatePoint {
  const StatePoint(this.at, this.step, {this.colour});
  final Color? colour;
  final DateTime at;
  final int? step;
}

/// Holds a known sample through its measured interval and leaves gaps open.
List<StatePoint> sampledStatePoints({
  required HostSeries series,
  required DateTime now,
  required int? Function(HostSeriesBucket) stepOf,
  Color Function(HostSeriesBucket)? colourOf,
}) {
  final result = <StatePoint>[];
  final width = Duration(seconds: series.bucketSeconds);
  for (var i = 0; i < series.buckets.length; i++) {
    final bucket = series.buckets[i];
    if (!bucket.start.isBefore(now)) continue;
    final next = i + 1 < series.buckets.length
        ? series.buckets[i + 1].start
        : null;
    final touches =
        next != null &&
        next.difference(bucket.start).inMilliseconds <=
            series.bucketSeconds * 1500;
    var end = touches ? next : bucket.start.add(width);
    if (end.isAfter(now)) end = now;
    final step = stepOf(bucket);
    final colour = colourOf?.call(bucket);
    result.add(StatePoint(bucket.start, step, colour: colour));
    if (step != null) result.add(StatePoint(end, step, colour: colour));
    if (!touches) result.add(StatePoint(end, null));
  }
  return result;
}

/// Incident levels on exact event boundaries, clipped to observed history.
List<StatePoint> incidentStatePoints({
  required HostSeries series,
  required DateTime now,
  required List<Incident> incidents,
  required String ruleId,
}) {
  final start = MetricChart.windowStart(series);
  if (start == null || !now.isAfter(start)) return const [];
  final matching = incidents
      .where(
        (i) =>
            i.ruleId == ruleId &&
            i.troubleSince.isBefore(now) &&
            (i.closedAt == null || i.closedAt!.isAfter(start)),
      )
      .toList();
  final duration = now.difference(start).inMilliseconds;
  final result = <StatePoint>[];
  for (final run in MetricChart.measuredSpans(
    series: series,
    start: start,
    end: now,
  )) {
    final from = start.add(
      Duration(milliseconds: (run.from * duration).round()),
    );
    final to = start.add(Duration(milliseconds: (run.to * duration).round()));
    if (!to.isAfter(from)) continue;
    final boundaries = <DateTime>{from, to};
    for (final incident in matching) {
      for (final time in [
        // The same moment the ribbon starts at: two drawings of one incident on
        // one chart must not begin in different places.
        incident.troubleSince,
        if (incident.closedAt != null) incident.closedAt!,
      ]) {
        if (time.isAfter(from) && time.isBefore(to)) boundaries.add(time);
      }
    }
    final times = boundaries.toList()..sort();
    var previous = 0;
    for (final time in times) {
      if (time == to) {
        result.add(StatePoint(time, previous));
        break;
      }
      var level = 0;
      for (final incident in matching) {
        if (!incident.troubleSince.isAfter(time) &&
            (incident.closedAt == null || incident.closedAt!.isAfter(time))) {
          final severity = incident.severity.isCritical ? 2 : 1;
          if (severity > level) level = severity;
        }
      }
      result.add(StatePoint(time, level));
      previous = level;
    }
    result.add(StatePoint(to, null));
  }
  return result;
}
