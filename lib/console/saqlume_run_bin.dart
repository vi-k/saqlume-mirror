import 'dart:async';
import 'dart:io';

import '../core/native/native_control.dart';
import '../core/platform/places.dart';

/// `SAQLUME_RUN_BIN`: the variable that names the helper's `saqlume-run`
/// to an agent of the window and to a shell of its terminals, so a script of
/// any project can queue its heavy runs through it.
const saqlumeRunBinVariable = 'SAQLUME_RUN_BIN';

/// Where the helper lays out its `saqlume-run`: on Linux in the folder of
/// the installed helper, which this window's `XDG_DATA_HOME` may not name
/// (task 456); else under [home].
String saqlumeRunBinPath(String home) =>
    NativeControl.linux?.helperFolders?.runBin ?? Places.forHome(home).runBin;

/// What to wait for before the first [saqlumeRunBin]: on Linux the first
/// word of where the helper is installed; null when there is nothing to
/// wait for.
Future<void>? saqlumeRunBinKnown() => NativeControl.linux?.firstHelperStatus;

/// [build], a shell's environment with [saqlumeRunBin] in it, once
/// [saqlumeRunBinKnown] is over; at once when there is nothing to wait for.
FutureOr<Map<String, String>> withSaqlumeRunBinKnown(
  Map<String, String> Function() build,
) {
  final known = saqlumeRunBinKnown();
  return known == null ? build() : known.then((_) => build());
}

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
