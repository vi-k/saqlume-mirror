import '../ipc/protocol_codec.dart';

/// One measurement of a whole agent process tree.
class AgentSample {
  const AgentSample({
    required this.sessionId,
    required this.capturedAt,
    required this.cpuPercent,
    required this.memoryBytes,
  });

  final String sessionId;
  final DateTime capturedAt;

  /// A share of the whole machine, the same base the host sample carries: 100
  /// means every core is busy at once.
  final double cpuPercent;
  final int memoryBytes;

  factory AgentSample.fromJson(Map<String, Object?> json) => AgentSample(
    sessionId: requiredString(json, 'session_id'),
    capturedAt: requiredDateTime(json, 'captured_at'),
    cpuPercent: requiredDouble(json, 'cpu_percent'),
    memoryBytes: requiredByteCount(json, 'memory_bytes'),
  );
}
