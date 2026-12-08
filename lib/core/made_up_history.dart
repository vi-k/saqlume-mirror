/// A stretch of machine history that never happened, for looking at the charts
/// with.
///
/// The colours worth checking are the ones a healthy machine never shows: the
/// load rule's three bands, the kernel's three levels of memory pressure, a gap
/// where nothing was measured, an incident open and an incident that lasted two
/// minutes. Waiting for a real day that has all of them is waiting for a bad
/// day, and by then the question of whether the colours read is not the one
/// being asked.
///
/// Everything is shaped over the fraction of the window rather than over the
/// clock, so the panel's hour and the dashboard's day show the same story at
/// their own lengths.
library;

import 'model/host_sample.dart';
import 'model/host_series.dart';
import 'model/incident.dart';
import 'model/lid_display_state.dart';

/// What the made-up machine has, when nothing real is known to scale against.
const madeUpMemoryTotalBytes = 32 * 1024 * 1024 * 1024;

/// The made-up day, ending at [end].
HostSeries madeUpHostSeries({
  required DateTime end,
  required int totalBytes,
  Duration span = const Duration(hours: 24),
  int bucketSeconds = 300,
}) {
  final start = end.toUtc().subtract(span);
  final count = span.inSeconds ~/ bucketSeconds;
  final buckets = <HostSeriesBucket>[];
  for (var index = 0; index < count; index += 1) {
    final at = index / count;
    // A stretch where the helper was not running. A chart that joined the two
    // ends would draw a slope across the one thing that never happened.
    //
    // In a quiet part of the day on purpose: nothing was measured then, so no
    // rule ran and no incident could have been open — a strip that said one was
    // under a chart with nothing in it would be teaching the owner to read
    // something that cannot happen.
    if (at >= 0.13 && at < 0.19) continue;
    final load = _load(at);
    final used = _memoryShare(at);
    final compressed = _compressedShare(at);
    int bytes(double share) => (share / 100 * totalBytes).round();
    buckets.add(
      HostSeriesBucket(
        start: start.add(Duration(seconds: index * bucketSeconds)),
        sampleCount: 60,
        cpuPercentAverage: load,
        cpuPercentPeak: (load + 9).clamp(0, 100),
        memoryUsedBytesAverage: bytes(used),
        memoryUsedBytesPeak: bytes(used + 3),
        swapDeltaBytes: 0,
        memoryCompressedBytesAverage: bytes(compressed),
        memoryCompressedBytesPeak: bytes(compressed + 1),
        memoryPressure: _pressure(at),
        thermalState: at < 0.3
            ? ThermalLevel.nominal
            : at < 0.55
            ? ThermalLevel.fair
            : at < 0.7
            ? ThermalLevel.serious
            : ThermalLevel.nominal,
        lidClosed: at >= 0.45 && at < 0.75,
        lidDisplayState: at < 0.45 || at >= 0.75
            ? LidDisplayState.openScreenOn
            : at < 0.55
            ? LidDisplayState.closedScreenOn
            : LidDisplayState.closedScreenOff,
        hasNameService: !(at >= 0.55 && at < 0.7),
      ),
    );
  }
  return HostSeries(bucketSeconds: bucketSeconds, buckets: buckets);
}

/// The incidents the made-up window holds, ending at [end].
///
/// Two of the processor's, one of them shorter than a pixel on a day-long
/// chart, and two of memory's — including the growth of swap, which is the one
/// thing about memory the chart's own colour cannot say.
List<Incident> madeUpIncidents({
  required DateTime end,
  Duration span = const Duration(hours: 24),
}) {
  final start = end.toUtc().subtract(span);
  Incident at(String rule, String severity, double from, double to) {
    DateTime moment(double fraction) => start.add(
      Duration(milliseconds: (span.inMilliseconds * fraction).round()),
    );
    return Incident(
      id: '$rule-$from',
      ruleId: rule,
      severityName: severity,
      status: IncidentStatus.recovered,
      message: 'made up',
      openedMessage: 'made up',
      openedAt: moment(from),
      closedAt: moment(to),
    );
  }

  // Each one under the stretch of the curve that would have opened it: the
  // strip is read against the chart above it, and a mark under a calm line
  // teaches the owner that the two have nothing to do with each other.
  return [
    at('host_cpu_sustained', 'warning', 0.30, 0.42),
    at('host_cpu_sustained', 'critical', 0.693, 0.755),
    // The spike below, which is a bucket or two wide: this is what the strip
    // draws at a hairline rather than dropping.
    at('host_cpu_sustained', 'warning', 0.877, 0.884),
    at('memory_pressure', 'warning', 0.47, 0.585),
    at('memory_pressure', 'critical', 0.585, 0.68),
    at('swap_growth', 'critical', 0.63, 0.66),
  ];
}

/// A shape that wanders through all three bands of the load rule, so the
/// gradient up the axis has something to change colour at.
double _load(double at) => switch (at) {
  < 0.17 => 22 + at * 106,
  < 0.33 => 40 + (at - 0.17) * 300,
  < 0.46 => 88 - (at - 0.33) * 133,
  < 0.58 => 30 + (at - 0.46) * 67,
  < 0.71 => 36 + (at - 0.58) * 431,
  < 0.79 => 92 - (at - 0.71) * 200,
  // A spike a bucket or two wide, so the chart has the case the strip below it
  // draws at a hairline.
  < 0.875 || >= 0.888 => 44 + (at - 0.79) * 50,
  _ => 90,
};

double _memoryShare(double at) => switch (at) {
  < 0.375 => 48 + at * 37,
  < 0.54 => 62 + (at - 0.375) * 121,
  < 0.67 => 82 + (at - 0.54) * 46,
  _ => 88 - (at - 0.67) * 58,
};

double _compressedShare(double at) => switch (at) {
  < 0.375 => 4 + at * 9,
  < 0.67 => 7.6 + (at - 0.375) * 52,
  _ => 23 - (at - 0.67) * 39,
};

/// The three levels the memory chart is coloured by, in the order a bad
/// afternoon brings them: calm, the kernel's warning, critical, and calm again
/// once the pressure lets go.
MemoryPressureLevel _pressure(double at) => switch (at) {
  < 0.46 => MemoryPressureLevel.normal,
  < 0.58 => MemoryPressureLevel.warning,
  < 0.67 => MemoryPressureLevel.critical,
  < 0.71 => MemoryPressureLevel.warning,
  _ => MemoryPressureLevel.normal,
};
