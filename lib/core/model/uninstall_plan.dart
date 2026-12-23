import '../ipc/protocol_codec.dart';

/// What removing saqlume would touch, as the helper counts it.
class UninstallPlan {
  const UninstallPlan({
    required this.integrations,
    required this.dataDirectoryBasename,
    required this.serviceManagementOwnedByUI,
    this.dataDirectory,
  });

  final List<String> integrations;
  final String dataDirectoryBasename;

  /// The helper's data folder, whole and without links; none from a helper
  /// older than task 431. On Linux it may be another than the window's, a
  /// helper set up under another `XDG_DATA_HOME`.
  final String? dataDirectory;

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
      dataDirectory: switch (json['data_directory']) {
        final String path when path.startsWith('/') => path,
        _ => null,
      },
    );
  }
}
