import 'dart:io';

/// Where the helper listens.
///
/// The path is the helper's to own; this only states it, because the socket is
/// the only way the app reaches the helper and nothing else in the app may
/// create anything under this directory.
String helperSocketPath({Map<String, String>? environment}) {
  final home = (environment ?? Platform.environment)['HOME'] ?? '';
  return '$home/Library/Application Support/Saqlume/run/helper.sock';
}
