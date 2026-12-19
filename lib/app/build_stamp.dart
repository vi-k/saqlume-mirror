import 'dart:convert';
import 'dart:io';

import '../core/platform/places.dart';

/// When this build was made, or null when nothing here can say.
///
/// The owner rebuilds all day, and the question he asks the window is not which
/// release it is — that number stands still between his builds — but whether
/// what he is looking at carries the change that was just made. The moment
/// answers that; a version does not.
///
/// Read off the bundle rather than stamped into it at build time. Nothing has to
/// be passed to `flutter build` for this to be true, so a build started by hand
/// or by an IDE answers as honestly as one started by our script — and a stamp
/// that is only right when the right script was used is a stamp that lies
/// exactly when it is needed.
///
/// The newest of the parts, not one of them: a change to the Dart moves the
/// kernel and leaves the executable where it was, and a change to the AppKit
/// side does the opposite. Release keeps the compiled Dart in `App.framework/App`
/// and has no kernel at all, so what is missing is skipped rather than counted.
/// A Linux bundle keeps them beside the executable: `lib/libapp.so` and
/// `data/flutter_assets/` (task 111).
DateTime? buildMoment({String? executablePath, PlacesSystem? system}) {
  final executable = File(executablePath ?? Platform.resolvedExecutable);
  final List<File> parts;
  switch (system ?? PlacesSystem.current) {
    case PlacesSystem.macos:
      final contents = executable.parent.parent.path;
      parts = [
        executable,
        File('$contents/Frameworks/App.framework/App'),
        File(
          '$contents/Frameworks/App.framework/Resources/flutter_assets/'
          'kernel_blob.bin',
        ),
      ];
    case PlacesSystem.linux:
      final bundle = executable.parent.path;
      parts = [
        executable,
        File('$bundle/lib/libapp.so'),
        File('$bundle/data/flutter_assets/kernel_blob.bin'),
      ];
  }
  DateTime? newest;
  for (final part in parts) {
    final DateTime made;
    try {
      if (!part.existsSync()) continue;
      made = part.lastModifiedSync();
    } on FileSystemException {
      // A part that cannot be read says nothing about when it was made, and the
      // window is not the place to report that: the line is a convenience, and
      // its absence is a smaller loss than a moment that is wrong.
      continue;
    }
    if (newest == null || made.isAfter(newest)) newest = made;
  }
  return newest;
}

/// Which release this bundle is, or null when nothing here can say.
///
/// The number a person quotes when something is wrong, and the only thing a
/// release shows about itself. The moment above answers a question only the
/// owner asks — whether the window carries the change he just made — and it
/// would mean nothing to anyone who did not build it.
///
/// One number for the application and the helper both, because they are one
/// bundle: the helper reads this same key from this same file for the update
/// check (`LiveHelperDaemon`), so a second source here could only ever
/// disagree with it.
///
/// Read off the bundle at runtime, like the moment, and for the same reason: a
/// number stamped in by a build script is right only when that script was used.
///
/// The plist is read with a pattern rather than parsed. `Info.plist` in a built
/// bundle is XML with one `<string>` after each `<key>`, and the SDK has no XML
/// reader; a dependency for one value would cost more than it is worth. A file
/// shaped otherwise gives nothing, which is the honest answer — an invented
/// version would be worse than a missing line.
///
/// A Linux bundle has no plist: its version is the one Flutter writes from
/// `pubspec.yaml` into `data/flutter_assets/version.json` (task 111).
String? bundleVersion({String? executablePath, PlacesSystem? system}) {
  final executable = File(executablePath ?? Platform.resolvedExecutable);
  if ((system ?? PlacesSystem.current) == PlacesSystem.linux) {
    return _linuxBundleVersion(executable);
  }
  final plist = File('${executable.parent.parent.path}/Info.plist');
  final String text;
  try {
    if (!plist.existsSync()) return null;
    text = plist.readAsStringSync();
  } on FileSystemException {
    return null;
  }
  final found = RegExp(
    r'<key>CFBundleShortVersionString</key>\s*<string>([^<]*)</string>',
  ).firstMatch(text);
  final version = found?.group(1)?.trim();
  return version == null || version.isEmpty ? null : version;
}

String? _linuxBundleVersion(File executable) {
  final file = File(
    '${executable.parent.path}/data/flutter_assets/version.json',
  );
  try {
    if (!file.existsSync()) return null;
    final json = jsonDecode(file.readAsStringSync());
    final version = json is Map<String, Object?> ? json['version'] : null;
    return version is String && version.trim().isNotEmpty
        ? version.trim()
        : null;
  } on FileSystemException {
    return null;
  } on FormatException {
    return null;
  }
}
