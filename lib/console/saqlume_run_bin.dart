import 'dart:io';

import '../core/platform/places.dart';

/// `SAQLUME_RUN_BIN`: the variable that names the helper's `saqlume-run`
/// to an agent of the window and to a shell of its terminals, so a script of
/// any project can queue its heavy runs through it.
const saqlumeRunBinVariable = 'SAQLUME_RUN_BIN';

/// Where the helper lays out its `saqlume-run`, under [home].
String saqlumeRunBinPath(String home) => Places.forHome(home).runBin;

/// [saqlumeRunBinPath] while it is a regular file its owner may run, through
/// any links on the way, and null otherwise.
///
/// Asked anew at every launch and every shell: the helper lays the file out
/// as it starts, and it may start after the window.
String? saqlumeRunBin(String home) {
  final path = saqlumeRunBinPath(home);
  final stat = FileStat.statSync(path);
  // 0x40 is 0o100: executable by its owner.
  return stat.type == FileSystemEntityType.file && (stat.mode & 0x40) != 0
      ? path
      : null;
}
