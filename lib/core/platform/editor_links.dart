import 'dart:io';

/// The code editors the window looks for, by the scheme of address each one
/// answers, and the address that opens a folder or a file in one of them —
/// the rules of `CodeEditors` in macos/Runner/CodeEditors.swift, for Linux,
/// where the window builds the address itself (task 111).
abstract final class EditorLinks {
  /// The schemes looked for, in the order the editors are offered.
  static const schemes = [
    'vscode',
    'vscode-insiders',
    'vscodium',
    'cursor',
    'windsurf',
    'antigravity-ide',
    'zed',
  ];

  /// The schemes whose folder's address asks for a window of its own, the
  /// VS Code family: without it VS Code opens a folder no window has in the
  /// window last in front, closing what was there (the owner's word of
  /// 2026-11-05). Zed takes everything after `zed://file` for its path, so
  /// its folder asks for nothing (task 92).
  static const windowAsked = {
    'vscode',
    'vscode-insiders',
    'vscodium',
    'cursor',
    'windsurf',
    'antigravity-ide',
  };

  /// The address that opens [path] in the editor answering [scheme], at
  /// [line] and [column] when given; a folder of the VS Code family in a
  /// window of its own. Null for a scheme not looked for, a path that is not
  /// absolute, or a place that is not a line.
  static Uri? address({
    required String scheme,
    required String path,
    int? line,
    int? column,
    bool Function(String path) isFolder = _isFolder,
  }) {
    if (!schemes.contains(scheme) || !path.startsWith('/')) return null;
    var place = '';
    if (line != null) {
      if (line <= 0) return null;
      place = ':$line';
      if (column != null) {
        if (column <= 0) return null;
        place += ':$column';
      }
    }
    final asksWindow =
        line == null && windowAsked.contains(scheme) && isFolder(path);
    // By segments: `Uri(path:)` leaves a `%` of the name as it is, and
    // `a%20b.txt` opened `a b.txt` (review of task 111, finding 8).
    final escaped = Uri(pathSegments: path.split('/')).path;
    return Uri(
      scheme: scheme,
      host: 'file',
      path: '$escaped$place',
      query: asksWindow ? 'windowId=_blank' : null,
    );
  }

  static bool _isFolder(String path) =>
      FileSystemEntity.typeSync(path) == FileSystemEntityType.directory;
}
