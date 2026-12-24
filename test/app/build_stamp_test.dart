import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/app/build_stamp.dart';
import 'package:saqlume/core/platform/places.dart';

/// The owner rebuilds the app all day and asks the window which build he is
/// looking at. The answer is read off the bundle itself, so a build started by
/// hand answers as truthfully as one started by our script.
void main() {
  late Directory bundle;

  void place(String path, {required DateTime modified}) {
    File('${bundle.path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync('x')
      ..setLastModifiedSync(modified);
  }

  setUp(() {
    bundle = Directory.systemTemp.createTempSync('saqlume-bundle');
    addTearDown(() => bundle.deleteSync(recursive: true));
  });

  /// What a release says about itself: the version of the bundle it is, read
  /// off the same key the helper reads for the update check. One number for
  /// both, because they are one bundle.
  test('the release version comes off the bundle it is in', () {
    place('Contents/MacOS/saqlume', modified: DateTime(2026, 9, 8));
    File('${bundle.path}/Contents/Info.plist')
      ..createSync(recursive: true)
      ..writeAsStringSync('''
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
\t<key>CFBundleName</key>
\t<string>saqlume</string>
\t<key>CFBundleShortVersionString</key>
\t<string>0.1.0</string>
\t<key>CFBundleVersion</key>
\t<string>1</string>
</dict>
</plist>
''');

    expect(
      bundleVersion(
        executablePath: '${bundle.path}/Contents/MacOS/saqlume',
        system: PlacesSystem.macos,
      ),
      '0.1.0',
    );
  });

  /// A bundle that cannot say says nothing, and the line is left out. A version
  /// invented here would be worse than no line at all: it is the one thing the
  /// owner of a release has to quote when something is wrong.
  test('a bundle with no plist says nothing rather than guessing', () {
    place('Contents/MacOS/saqlume', modified: DateTime(2026, 9, 8));

    expect(
      bundleVersion(
        executablePath: '${bundle.path}/Contents/MacOS/saqlume',
        system: PlacesSystem.macos,
      ),
      isNull,
    );
  });

  /// A change to the Dart moves the kernel and leaves the executable where it
  /// was. Reading the executable alone would have answered «20:06» about a
  /// window carrying code from 22:14 — the very mistake the line is there to
  /// stop.
  test('the moment is the newest part of the build', () {
    place('Contents/MacOS/saqlume', modified: DateTime(2026, 9, 4, 20, 6));
    place(
      'Contents/Frameworks/App.framework/Resources/flutter_assets/'
      'kernel_blob.bin',
      modified: DateTime(2026, 9, 4, 22, 14),
    );

    expect(
      buildMoment(
        executablePath: '${bundle.path}/Contents/MacOS/saqlume',
        system: PlacesSystem.macos,
      ),
      DateTime(2026, 9, 4, 22, 14),
    );
  });

  /// Release has no kernel at all — the compiled Dart lives in the framework's
  /// own binary — so a part that is not there is skipped rather than counted as
  /// the beginning of time.
  test('and release is answered by the framework it does have', () {
    place('Contents/MacOS/saqlume', modified: DateTime(2026, 9, 4, 20, 6));
    place(
      'Contents/Frameworks/App.framework/App',
      modified: DateTime(2026, 9, 4, 21, 30),
    );

    expect(
      buildMoment(
        executablePath: '${bundle.path}/Contents/MacOS/saqlume',
        system: PlacesSystem.macos,
      ),
      DateTime(2026, 9, 4, 21, 30),
    );
  });

  /// A bundle laid out some other way says nothing rather than something wrong.
  test('and nothing at all when there is no bundle to read', () {
    expect(
      buildMoment(executablePath: '${bundle.path}/nowhere/saqlume'),
      isNull,
    );
  });
}
