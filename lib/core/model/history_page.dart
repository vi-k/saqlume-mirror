import '../ipc/protocol_codec.dart';
import 'agent_sample.dart';
import 'host_sample.dart';
import 'incident.dart';

/// One answer to `query_history`.
///
/// The helper shares a single row budget between the three lists, so a page can
/// be short in one of them and full in another; [nextCursor] is what is left of
/// the window when the budget ran out.
class HistoryPage {
  const HistoryPage({
    required this.hostSamples,
    required this.agentSamples,
    required this.incidents,
    this.nextCursor,
  });

  final List<HostSample> hostSamples;
  final List<AgentSample> agentSamples;
  final List<Incident> incidents;
  final HistoryCursor? nextCursor;

  factory HistoryPage.fromJson(Map<String, Object?> json) => HistoryPage(
    hostSamples: List.unmodifiable(
      requiredObjectList(json, 'host_samples').map(HostSample.fromJson),
    ),
    agentSamples: List.unmodifiable(
      requiredObjectList(json, 'agent_samples').map(AgentSample.fromJson),
    ),
    incidents: List.unmodifiable(
      requiredObjectList(json, 'incidents').map(Incident.fromJson),
    ),
    nextCursor: json['next_cursor'] == null
        ? null
        : HistoryCursor.fromJson(requiredObject(json, 'next_cursor')),
  );

  static const empty = HistoryPage(
    hostSamples: [],
    agentSamples: [],
    incidents: [],
  );
}

class HistoryCursor {
  const HistoryCursor({
    required this.timestamp,
    required this.recordKind,
    required this.rowId,
  });

  final DateTime timestamp;
  final int recordKind;
  final int rowId;

  factory HistoryCursor.fromJson(Map<String, Object?> json) => HistoryCursor(
    timestamp: requiredDateTime(json, 'timestamp'),
    recordKind: requiredInt(json, 'record_kind'),
    rowId: requiredInt(json, 'row_id'),
  );
}
