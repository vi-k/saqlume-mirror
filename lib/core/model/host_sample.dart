import '../ipc/protocol_codec.dart';
import 'lid_display_state.dart';

enum MemoryPressureLevel { unknown, normal, warning, critical }

/// How hot the machine runs. [unknown] is no reading: a Linux machine
/// without thermal zones that name their trip points (task 109); macOS always
/// has one. First, so a fold by index takes any reading over it, as
/// [MemoryPressureLevel.unknown].
enum ThermalLevel { unknown, nominal, fair, serious, critical }

class HostSample {
  factory HostSample({
    required DateTime capturedAt,
    required double cpuPercent,
    required int memoryUsedBytes,
    required int memoryTotalBytes,
    int memoryCompressedBytes = 0,
    MemoryPressureLevel memoryPressure = MemoryPressureLevel.unknown,
    int swapDeltaBytes = 0,
    ThermalLevel thermalState = ThermalLevel.nominal,
    int diskFreeBytes = 0,
    double diskFreePercent = 0,
    int userProcessCount = 0,
    bool lidHeld = false,
    bool lidClosed = false,
    LidDisplayState? lidDisplayState,
    bool? hasNameService,
  }) {
    if (![
          memoryUsedBytes,
          memoryTotalBytes,
          memoryCompressedBytes,
          swapDeltaBytes,
          diskFreeBytes,
        ].every(isByteCount) ||
        userProcessCount < 0) {
      throw invalidProtocolMessage();
    }
    return HostSample._(
      capturedAt: capturedAt,
      cpuPercent: cpuPercent,
      memoryUsedBytes: memoryUsedBytes,
      memoryTotalBytes: memoryTotalBytes,
      memoryCompressedBytes: memoryCompressedBytes,
      memoryPressure: memoryPressure,
      swapDeltaBytes: swapDeltaBytes,
      thermalState: thermalState,
      diskFreeBytes: diskFreeBytes,
      diskFreePercent: diskFreePercent,
      userProcessCount: userProcessCount,
      lidHeld: lidHeld,
      lidClosed: lidClosed,
      lidDisplayState: lidDisplayState,
      hasNameService: hasNameService,
    );
  }

  const HostSample._({
    required this.capturedAt,
    required this.cpuPercent,
    required this.memoryUsedBytes,
    required this.memoryTotalBytes,
    required this.memoryCompressedBytes,
    required this.memoryPressure,
    required this.swapDeltaBytes,
    required this.thermalState,
    required this.diskFreeBytes,
    required this.diskFreePercent,
    required this.userProcessCount,
    required this.lidHeld,
    required this.lidClosed,
    required this.lidDisplayState,
    required this.hasNameService,
  });

  final DateTime capturedAt;

  /// Processor consumption as a share of the whole machine: 100 means every core
  /// is busy at once. The helper carries this base in its type; nothing on this
  /// side converts the value, so it stays a plain number until something does.
  final double cpuPercent;
  final int memoryUsedBytes;
  final int memoryTotalBytes;
  final int memoryCompressedBytes;
  final MemoryPressureLevel memoryPressure;
  final int swapDeltaBytes;
  final ThermalLevel thermalState;

  /// Whether saqlume was holding the lid shut when this was measured — the one
  /// thing in a host sample that is saqlume's own doing rather than the
  /// machine's. False from a helper too old to say, which is the truth about
  /// that helper: it held nothing.
  final bool lidHeld;

  /// Whether the lid was shut when this was measured — a different question
  /// from [lidHeld], and the one the machine block draws. The hold also stands
  /// with the lid up while agents work, and a lid shut without a hold is the
  /// ordinary case. False from a helper too old to say, which is honest rather
  /// than convenient: such a helper was not reporting the lid open either.
  final bool lidClosed;

  /// Whether a DNS name service was available; null when unmeasured.
  final bool? hasNameService;

  /// A jointly observed laptop lid and built-in screen state.
  final LidDisplayState? lidDisplayState;
  final int diskFreeBytes;
  final double diskFreePercent;
  final int userProcessCount;

  factory HostSample.fromJson(Map<String, Object?> json) => HostSample(
    capturedAt: requiredDateTime(json, 'captured_at'),
    cpuPercent: requiredDouble(json, 'cpu_percent'),
    memoryUsedBytes: requiredByteCount(json, 'memory_used_bytes'),
    memoryTotalBytes: requiredByteCount(json, 'memory_total_bytes'),
    memoryCompressedBytes: requiredByteCount(json, 'memory_compressed_bytes'),
    memoryPressure: _memoryPressure(json),
    swapDeltaBytes: requiredByteCount(json, 'swap_delta_bytes'),
    thermalState: _thermalState(json),
    lidHeld: json['lid_held'] == true,
    lidClosed: json['lid_closed'] == true,
    lidDisplayState: LidDisplayState.fromWire(json['lid_display_state']),
    hasNameService: optionalNameService(json),
    diskFreeBytes: requiredByteCount(json, 'disk_free_bytes'),
    diskFreePercent: requiredDouble(json, 'disk_free_percent'),
    userProcessCount: _requiredProcessCount(json),
  );
}

MemoryPressureLevel _memoryPressure(Map<String, Object?> json) {
  switch (requiredString(json, 'memory_pressure')) {
    case 'unknown':
      return MemoryPressureLevel.unknown;
    case 'normal':
      return MemoryPressureLevel.normal;
    case 'warning':
      return MemoryPressureLevel.warning;
    case 'critical':
      return MemoryPressureLevel.critical;
    default:
      throw invalidProtocolMessage();
  }
}

ThermalLevel _thermalState(Map<String, Object?> json) {
  switch (requiredString(json, 'thermal_state')) {
    case 'unknown':
      return ThermalLevel.unknown;
    case 'nominal':
      return ThermalLevel.nominal;
    case 'fair':
      return ThermalLevel.fair;
    case 'serious':
      return ThermalLevel.serious;
    case 'critical':
      return ThermalLevel.critical;
    default:
      throw invalidProtocolMessage();
  }
}

int _requiredProcessCount(Map<String, Object?> json) {
  final value = requiredInt(json, 'user_process_count');
  if (value < 0) {
    throw invalidProtocolMessage();
  }
  return value;
}

/// An absent network reading stays unknown rather than becoming offline.
bool? optionalNameService(Map<String, Object?> json) =>
    switch (json['has_name_service']) {
      null => null,
      final bool value => value,
      _ => throw invalidProtocolMessage(),
    };

/// Any observed outage wins; online requires every sample to be known.
bool? aggregateNameService(Iterable<bool?> values) {
  var unknown = false;
  var seen = false;
  for (final value in values) {
    seen = true;
    if (value == false) return false;
    if (value == null) unknown = true;
  }
  return seen && !unknown ? true : null;
}
