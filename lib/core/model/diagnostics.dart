import '../ipc/protocol_codec.dart';

/// One file a diagnostic export would contain, and the fields it would carry.
class DiagnosticManifestFile {
  const DiagnosticManifestFile({required this.path, required this.fields});

  final String path;
  final List<String> fields;

  factory DiagnosticManifestFile.fromJson(Map<String, Object?> json) {
    final fields = json['fields'];
    if (fields is! List) throw invalidProtocolMessage();
    return DiagnosticManifestFile(
      path: requiredString(json, 'path'),
      fields: fields.map((field) {
        if (field is! String) throw invalidProtocolMessage();
        return field;
      }).toList(),
    );
  }
}

/// Everything an export would write, offered before anything is written.
///
/// [approvalHash] is what the owner approves: the export refuses any hash but
/// the one belonging to the manifest that was actually shown.
class DiagnosticManifest {
  const DiagnosticManifest({
    required this.version,
    required this.createdAt,
    required this.files,
    required this.approvalHash,
  });

  final int version;
  final DateTime createdAt;
  final List<DiagnosticManifestFile> files;
  final String approvalHash;

  factory DiagnosticManifest.fromJson(Map<String, Object?> json) =>
      DiagnosticManifest(
        version: requiredInt(json, 'version'),
        createdAt: requiredDateTime(json, 'created_at'),
        files: requiredObjectList(
          json,
          'files',
        ).map(DiagnosticManifestFile.fromJson).toList(),
        approvalHash: requiredString(json, 'approval_hash'),
      );
}
