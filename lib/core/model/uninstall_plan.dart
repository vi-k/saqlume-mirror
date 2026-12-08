import '../ipc/protocol_codec.dart';

/// What removing saqlume would touch, as the helper counts it.
class UninstallPlan {
  const UninstallPlan({
    required this.integrations,
    required this.dataDirectoryBasename,
    required this.serviceManagementOwnedByUI,
  });

  final List<String> integrations;
  final String dataDirectoryBasename;

  /// The helper cannot unregister its own LaunchAgent; when this is set, the
  /// app must do it after the helper has stopped.
  final bool serviceManagementOwnedByUI;

  factory UninstallPlan.fromJson(Map<String, Object?> json) {
    final integrations = json['integrations'];
    if (integrations is! List) throw invalidProtocolMessage();
    final owned = json['service_management_owned_by_ui'];
    if (owned is! bool) throw invalidProtocolMessage();
    return UninstallPlan(
      integrations: integrations.map((integration) {
        if (integration is! String) throw invalidProtocolMessage();
        return integration;
      }).toList(),
      dataDirectoryBasename: requiredString(json, 'data_directory_basename'),
      serviceManagementOwnedByUI: owned,
    );
  }
}
