import '../ipc/protocol_codec.dart';
import 'host_sample.dart';
import 'lid_display_state.dart';
import 'protocol_values.dart';

/// One stretch of time with the host measurements taken during it collapsed
/// into a few numbers.
///
/// The average and the peak both travel because neither can be recovered from
/// the other: the average says what the machine was generally doing, the peak
/// says whether something pinned it inside those minutes.
class HostSeriesBucket {
  const HostSeriesBucket({
    required this.start,
    required this.sampleCount,
    required this.cpuPercentAverage,
    required this.cpuPercentPeak,
    required this.memoryUsedBytesAverage,
    required this.memoryUsedBytesPeak,
    required this.swapDeltaBytes,
    this.memoryCompressedBytesAverage,
    this.memoryCompressedBytesPeak,
    this.memoryPressure = MemoryPressureLevel.unknown,
    this.thermalState = ThermalLevel.nominal,
    this.lidHeld = false,
    this.lidClosed = false,
    this.lidDisplayState,
    this.hasNameService,
  });

  /// One raw sample seen as a bucket of its own, which is what the live stream
  /// delivers between history answers.
  factory HostSeriesBucket.ofSample(HostSample sample) => HostSeriesBucket(
    start: sample.capturedAt,
    sampleCount: 1,
    cpuPercentAverage: sample.cpuPercent,
    cpuPercentPeak: sample.cpuPercent,
    memoryUsedBytesAverage: sample.memoryUsedBytes,
    memoryUsedBytesPeak: sample.memoryUsedBytes,
    swapDeltaBytes: sample.swapDeltaBytes,
    memoryCompressedBytesAverage: sample.memoryCompressedBytes,
    memoryCompressedBytesPeak: sample.memoryCompressedBytes,
    memoryPressure: sample.memoryPressure,
    thermalState: sample.thermalState,
    lidHeld: sample.lidHeld,
    lidClosed: sample.lidClosed,
    lidDisplayState: sample.lidDisplayState,
    hasNameService: sample.hasNameService,
  );

  final DateTime start;
  final int sampleCount;
  final double cpuPercentAverage;
  final double cpuPercentPeak;
  final int memoryUsedBytesAverage;
  final int memoryUsedBytesPeak;
  final int swapDeltaBytes;

  /// Compressed memory, folded like the memory in use. Nothing from a helper
  /// that predates the field, and the chart leaves the line out rather than
  /// drawing a nought.
  final int? memoryCompressedBytesAverage;
  final int? memoryCompressedBytesPeak;

  /// The worst the machine was pressed for memory inside this bucket, and the
  /// colour the memory chart is drawn in: how much memory is in use decides
  /// nothing, and the kernel's own three levels decide everything. Unknown from
  /// a helper too old to say, and drawn as calm — marking ignorance as alarm
  /// would say more than is known.
  final MemoryPressureLevel memoryPressure;

  /// The hottest the machine admitted to being inside this bucket. Not degrees:
  /// four steps of how hard the OS was throttling itself, which is all macOS
  /// gives without a private interface. Calm from a helper too old to say.
  final ThermalLevel thermalState;

  /// Whether saqlume was holding the lid shut at any point inside this bucket.
  /// False from a helper too old to say, which is the truth: it held nothing.
  final bool lidHeld;

  /// Whether the lid was shut at any point inside this bucket — the worst step
  /// of its samples, the way every other state here is folded. False from a
  /// helper too old to say.
  final bool lidClosed;

  /// DNS availability, or null when this interval has no definite reading.
  final bool? hasNameService;

  /// A jointly observed laptop lid and built-in screen state.
  final LidDisplayState? lidDisplayState;

  factory HostSeriesBucket.fromJson(Map<String, Object?> json) =>
      HostSeriesBucket(
        start: requiredDateTime(json, 'start'),
        sampleCount: requiredInt(json, 'sample_count'),
        cpuPercentAverage: requiredDouble(json, 'cpu_percent_average'),
        cpuPercentPeak: requiredDouble(json, 'cpu_percent_peak'),
        memoryUsedBytesAverage: requiredByteCount(
          json,
          'memory_used_bytes_average',
        ),
        memoryUsedBytesPeak: requiredByteCount(json, 'memory_used_bytes_peak'),
        swapDeltaBytes: requiredByteCount(json, 'swap_delta_bytes'),
        memoryCompressedBytesAverage:
            json['memory_compressed_bytes_average'] == null
            ? null
            : requiredByteCount(json, 'memory_compressed_bytes_average'),
        memoryCompressedBytesPeak: json['memory_compressed_bytes_peak'] == null
            ? null
            : requiredByteCount(json, 'memory_compressed_bytes_peak'),
        memoryPressure:
            enumFromWireName(
              json['memory_pressure'],
              MemoryPressureLevel.values,
            ) ??
            MemoryPressureLevel.unknown,
        thermalState:
            enumFromWireName(json['thermal_state'], ThermalLevel.values) ??
            ThermalLevel.nominal,
        lidHeld: json['lid_held'] == true,
        lidClosed: json['lid_closed'] == true,
        lidDisplayState: LidDisplayState.fromWire(json['lid_display_state']),
        hasNameService: optionalNameService(json),
      );
}

/// Host history at the density a chart can draw.
///
/// A bucket with no samples is absent rather than zero: the helper was not
/// running then, and a chart must show that as a gap instead of an idle
/// machine.
class HostSeries {
  const HostSeries({
    required this.bucketSeconds,
    required this.buckets,
    this.from,
  });

  final int bucketSeconds;
  final List<HostSeriesBucket> buckets;

  /// Where a chart of it begins, however late the first bucket: a week of
  /// which a day was measured is drawn a week wide, its first six days empty
  /// (task 565). With none it begins at the first bucket.
  final DateTime? from;

  HostSeries startingAt(DateTime moment) => HostSeries(
    bucketSeconds: bucketSeconds,
    buckets: buckets,
    from: moment.toUtc(),
  );

  factory HostSeries.fromJson(Map<String, Object?> json) => HostSeries(
    bucketSeconds: requiredInt(json, 'bucket_seconds'),
    buckets: List.unmodifiable(
      requiredObjectList(json, 'buckets').map(HostSeriesBucket.fromJson),
    ),
  );

  static const empty = HostSeries(bucketSeconds: 300, buckets: []);
}
