import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/model/host_series.dart';
import '../../core/model/incident.dart';
import 'metric_chart.dart';

/// One stretch of a chart during which an incident was open.
class RibbonSpan {
  const RibbonSpan({
    required this.from,
    required this.to,
    required this.critical,
  });

  /// Where the stretch begins and ends as a share of the chart's width, from
  /// the left edge.
  final double from;
  final double to;

  /// The worst it got. Two levels rather than the severity itself: the ribbon
  /// has two colours, and a third word would have to invent a third.
  final bool critical;

  /// By value, because that is the question the painter asks: two stretches at
  /// the same place in the same colour are the same bar, whoever built them.
  @override
  bool operator ==(Object other) =>
      other is RibbonSpan &&
      other.from == from &&
      other.to == to &&
      other.critical == critical;

  @override
  int get hashCode => Object.hash(from, to, critical);
}

/// A strip under a chart saying when a rule about it had an incident open.
///
/// The chart's own colour says how the machine was doing; this says when
/// saqlume thought it worth telling the owner. The two are not the same thing
/// and neither replaces the other: a short spike is coloured but opens nothing,
/// and a condition that holds opens an incident long after the colour changed.
class IncidentRibbon extends StatelessWidget {
  const IncidentRibbon({
    super.key,
    required this.incidents,
    required this.rules,
    required this.series,
    required this.now,
    this.height = 4,
  });

  final List<Incident> incidents;

  /// Which rules this chart answers for. A ribbon that showed every rule would
  /// say the same thing under both charts and tell the owner nothing about
  /// either.
  final Set<String> rules;

  /// The same two inputs the chart above is drawn from, so the strip stands
  /// against the same window.
  final HostSeries series;
  final DateTime now;

  /// How thick the strip is. Where it goes is not its own business any more:
  /// the chart draws it in the room it keeps under its floor, and it is laid
  /// out from the same numbers the axis is.
  final double height;

  @override
  Widget build(BuildContext context) {
    final start = MetricChart.windowStart(series);
    final spans = start == null
        ? const <RibbonSpan>[]
        : ribbonSpans(
            incidents: incidents,
            rules: rules,
            start: start,
            end: now.toUtc(),
          );
    return SizedBox(
      height: height,
      child: CustomPaint(
        key: const Key('incident-ribbon'),
        painter: _RibbonPainter(
          spans: spans,
          measured: start == null
              ? const []
              : MetricChart.measuredSpans(
                  series: series,
                  start: start,
                  end: now.toUtc(),
                ),
          // The calm green the charts draw a quiet reading in, by the owner's
          // word (2026-09-08): this is a line on the same drawing, and grey
          // made it read as part of the frame rather than as something
          // measured. What was going on is still said by the two colours over
          // it.
          track: Theme.of(context).colorScheme.primary,
          warm: MetricChart.warmColour,
          hot: MetricChart.hotColour,
          radius: height / 2,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

/// The stretches to paint, in the chart's own coordinates.
///
/// An incident still open runs to the right edge, which is now; one that opened
/// before the window began is clipped to it rather than dropped, because it was
/// open for all of the part being drawn.
List<RibbonSpan> ribbonSpans({
  required List<Incident> incidents,
  required Set<String> rules,
  required DateTime start,
  required DateTime end,
}) {
  final span = end.difference(start).inMilliseconds;
  if (span <= 0) return const [];
  double at(DateTime moment) =>
      (moment.difference(start).inMilliseconds / span).clamp(0.0, 1.0);
  final spans = <RibbonSpan>[];
  for (final incident in incidents) {
    if (!rules.contains(incident.ruleId)) continue;
    final closed = incident.closedAt ?? end;
    // Drawn from where the trouble began rather than from where the rule got to
    // speak: a rule waits, and one that reads a window speaks about samples older
    // than itself, so a mark dated by the opening sat beside a calm stretch of
    // the very curve that had caused it.
    final began = incident.troubleSince;
    if (closed.isBefore(start) || began.isAfter(end)) continue;
    final from = at(began);
    final to = at(closed);
    if (to <= from) continue;
    spans.add(
      RibbonSpan(from: from, to: to, critical: incident.severity.isCritical),
    );
  }
  return spans;
}

class _RibbonPainter extends CustomPainter {
  const _RibbonPainter({
    required this.spans,
    required this.measured,
    required this.track,
    required this.warm,
    required this.hot,
    required this.radius,
  });

  final List<RibbonSpan> spans;

  /// Where the window was measured at all. The strip is drawn on these and
  /// nowhere else: time nobody watched gets no line, the same way the chart
  /// above breaks its own.
  final List<({double from, double to})> measured;

  /// The colour of the strip where nothing was open, by the owner's word
  /// (2026-09-08): the same grey the machine block's rows stand on.
  ///
  /// It used to be nothing at all, and a strip that is invisible until it has
  /// something to say is a strip nobody knows is there — the owner read the
  /// bars as marks that appear from nowhere rather than as a line that is
  /// mostly quiet.
  final Color track;
  final Color warm;
  final Color hot;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final trackPaint = Paint()..color = track;
    for (final run in measured) {
      final left = run.from * size.width;
      final width = ((run.to - run.from) * size.width).clamp(1.0, size.width);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(left, 0, width, size.height),
          Radius.circular(radius),
        ),
        trackPaint,
      );
    }
    // Two for the frame, not one per stretch: a day of incidents is a hundred
    // bars, and each used to allocate its own to say one of two colours.
    final warmPaint = Paint()..color = warm;
    final hotPaint = Paint()..color = hot;
    for (final span in spans) {
      final left = span.from * size.width;
      // Never thinner than a hairline: a two-minute incident on a day-long
      // chart is a fraction of a pixel wide, and the owner asked to see when
      // it happened, not how briefly.
      final width = ((span.to - span.from) * size.width).clamp(2.0, size.width);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(left, 0, width, size.height),
          Radius.circular(radius),
        ),
        span.critical ? hotPaint : warmPaint,
      );
    }
  }

  @override
  bool shouldRepaint(_RibbonPainter old) =>
      // The stretches themselves, not how many of them there are. The window
      // slides — its end is now — so every bar moves left with each snapshot
      // while the count stays the same, and a painter answering «nothing
      // changed» to that only looked right because the chart beside it kept
      // dirtying the layer they shared.
      !listEquals(old.spans, spans) ||
      !listEquals(old.measured, measured) ||
      old.track != track ||
      old.warm != warm ||
      old.hot != hot ||
      old.radius != radius;
}

/// Which rules each chart answers for.
class ChartRules {
  const ChartRules._();

  /// The machine's own processor load. The rules about one agent's tree are
  /// not here: they are about a session, and the chart is about the machine.
  static const processor = {'host_cpu_sustained'};

  /// The growth of swap, and nothing else — by the owner's word.
  ///
  /// `memory_pressure` is not here although the strip sits under the memory
  /// chart. That rule is declared with no duration and a minute of recovery, so
  /// it opens the moment the kernel says «warning» and closes a minute after it
  /// stops: the strip would repeat the chart's own colour almost exactly. Swap
  /// growing is the one thing about memory the colour cannot say, so it is the
  /// one thing the strip says.
  static const memory = {'swap_growth'};
}
