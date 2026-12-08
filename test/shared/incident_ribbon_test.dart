import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/core/model/host_series.dart';
import 'package:saqlume/core/model/incident.dart';
import 'package:saqlume/shared/charts/incident_ribbon.dart';

/// The strip under a chart says when a rule about that chart had an incident
/// open. The chart's own colour says how the machine was; these are different
/// questions, and a short spike that opens nothing is coloured while the strip
/// stays empty.
void main() {
  final start = DateTime.utc(2026, 8, 24, 9);
  final now = DateTime.utc(2026, 8, 24, 10);

  HostSeries series() => HostSeries(
    bucketSeconds: 300,
    buckets: [
      HostSeriesBucket(
        start: start,
        sampleCount: 1,
        cpuPercentAverage: 5,
        cpuPercentPeak: 5,
        memoryUsedBytesAverage: 1,
        memoryUsedBytesPeak: 1,
        swapDeltaBytes: 0,
      ),
    ],
  );

  Incident incident({
    required String ruleId,
    required String severity,
    required DateTime openedAt,
    DateTime? closedAt,
  }) => Incident(
    id: '$ruleId-${openedAt.millisecondsSinceEpoch}',
    ruleId: ruleId,
    severityName: severity,
    status: closedAt == null
        ? IncidentStatus.active
        : IncidentStatus.recovered,
    message: 'x',
    openedMessage: 'x',
    openedAt: openedAt,
    closedAt: closedAt,
  );

  test('an incident of another chart is not on this one', () {
    final spans = ribbonSpans(
      incidents: [
        incident(
          ruleId: 'memory_pressure',
          severity: 'warning',
          openedAt: start.add(const Duration(minutes: 10)),
          closedAt: start.add(const Duration(minutes: 20)),
        ),
      ],
      rules: ChartRules.processor,
      start: start,
      end: now,
    );

    expect(spans, isEmpty);
  });

  test('a closed incident covers its own stretch', () {
    final spans = ribbonSpans(
      incidents: [
        incident(
          ruleId: 'host_cpu_sustained',
          severity: 'critical',
          openedAt: start.add(const Duration(minutes: 15)),
          closedAt: start.add(const Duration(minutes: 30)),
        ),
      ],
      rules: ChartRules.processor,
      start: start,
      end: now,
    );

    expect(spans.single.from, closeTo(0.25, 0.001));
    expect(spans.single.to, closeTo(0.5, 0.001));
    expect(spans.single.critical, isTrue);
  });

  /// Still open means still true, so the strip runs to the right edge — which
  /// is now.
  test('an open incident runs to the edge of the chart', () {
    final spans = ribbonSpans(
      incidents: [
        incident(
          ruleId: 'swap_growth',
          severity: 'warning',
          openedAt: start.add(const Duration(minutes: 45)),
        ),
      ],
      rules: ChartRules.memory,
      start: start,
      end: now,
    );

    expect(spans.single.from, closeTo(0.75, 0.001));
    expect(spans.single.to, 1);
    expect(spans.single.critical, isFalse);
  });

  /// One that began before the window is clipped rather than dropped: it was
  /// open for all of the part being drawn.
  test('an incident older than the window is clipped to it', () {
    final spans = ribbonSpans(
      incidents: [
        incident(
          ruleId: 'swap_growth',
          severity: 'warning',
          openedAt: start.subtract(const Duration(hours: 3)),
          closedAt: start.add(const Duration(minutes: 30)),
        ),
        incident(
          ruleId: 'swap_growth',
          severity: 'warning',
          openedAt: start.subtract(const Duration(days: 2)),
          closedAt: start.subtract(const Duration(days: 2, minutes: -5)),
        ),
      ],
      rules: ChartRules.memory,
      start: start,
      end: now,
    );

    expect(spans.single.from, 0);
    expect(spans.single.to, closeTo(0.5, 0.001));
  });

  /// The memory chart's own colour already says what the kernel felt, so the
  /// strip under it answers for the one thing the colour cannot say.
  test('the strip under memory says nothing the chart already says', () {
    final spans = ribbonSpans(
      incidents: [
        incident(
          ruleId: 'memory_pressure',
          severity: 'critical',
          openedAt: start.add(const Duration(minutes: 10)),
          closedAt: start.add(const Duration(minutes: 20)),
        ),
      ],
      rules: ChartRules.memory,
      start: start,
      end: now,
    );

    expect(spans, isEmpty);
  });

  /// The window slides: `end` is now, so every stretch moves left with each
  /// snapshot. The painter compared the length of the list and nothing else, so
  /// it answered «nothing changed» to a strip whose every bar had moved — and
  /// the only reason the screen stayed right was that the chart beside it kept
  /// dirtying the shared layer.
  testWidgets('the strip repaints when its stretches have moved', (
    tester,
  ) async {
    Future<void> pumpAt(DateTime at) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 200,
            child: IncidentRibbon(
              incidents: [
                // Opened inside the window rather than at its edge: a stretch
                // that starts where the window starts stays at zero however far
                // the window slides, and would prove nothing.
                incident(
                  ruleId: 'host_cpu_sustained',
                  severity: 'warning',
                  openedAt: start.add(const Duration(minutes: 30)),
                ),
              ],
              rules: ChartRules.processor,
              series: series(),
              now: at,
            ),
          ),
        ),
      ),
    );
    CustomPainter painter() => tester
        .widget<CustomPaint>(find.byKey(const Key('incident-ribbon')))
        .painter!;

    await pumpAt(now);
    final before = painter();
    await pumpAt(now.add(const Duration(minutes: 30)));

    expect(painter().shouldRepaint(before), isTrue);
  });

  /// Where the strip goes is the chart's business now — it is drawn in the room
  /// the chart keeps under its floor, and laid out from the same numbers the
  /// axis is. What the strip still answers for is its own thickness.
  testWidgets('the strip is drawn at the thickness it was given', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 200,
            child: IncidentRibbon(
              incidents: [
                incident(
                  ruleId: 'host_cpu_sustained',
                  severity: 'warning',
                  openedAt: start,
                ),
              ],
              rules: ChartRules.processor,
              series: series(),
              now: now,
            ),
          ),
        ),
      ),
    );

    final strip = tester.getRect(find.byKey(const Key('incident-ribbon')));
    expect(strip.left, 0);
    expect(strip.height, 4);
  });
}
