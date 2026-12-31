@Tags(['macos'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `scripts/release_mac.sh`, `scripts/package_dmg.sh` and the strict modes of
/// `scripts/verify_bundle.sh` (task 634). Apple, the keychain, codesign and
/// the build are stand-ins: nothing is signed and nothing leaves this Mac.
void main() {
  late _Desk desk;

  setUp(() {
    desk = _Desk();
    addTearDown(desk.dispose);
  });

  group('package_dmg.sh', () {
    late File image;

    setUp(() {
      desk
        ..bundle()
        ..standIn('scripts/verify_bundle.sh', r'''
echo "verify $2" >>"$DESK/calls"
if [[ -e "$DESK/on-verify$2" ]]; then source "$DESK/on-verify$2"; fi
''');
      Directory('${desk.path}/out').createSync();
      image = File('${desk.path}/out/Saqlume-1.2.3.dmg');
    });

    ProcessResult pack({String? profile = 'case'}) => desk.run(
      'package_dmg.sh',
      [desk.app, image.path],
      {'SAQLUME_NOTARY_PROFILE': ?profile},
    );

    test('the app has its ticket before the image closes over it', () {
      final result = pack();
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(desk.calls, [
        'verify --signed',
        'submit app.zip',
        'staple saqlume.app',
        'validate saqlume.app',
        'verify --release',
        'hdiutil Applications saqlume.app',
        'codesign --sign Developer ID Application: Case (TEAM) --timestamp',
        'submit image.dmg',
        'staple image.dmg',
        'validate image.dmg',
        'spctl image.dmg',
      ]);
      expect(image.readAsStringSync(), 'image\n');
      expect(desk.names('out'), ['Saqlume-1.2.3.dmg']);
    });

    for (final (what, prepare, words) in <(String, void Function(), String)>[
      (
        'a bundle not fit for Apple',
        () => desk.during('verify--signed', 'exit 1'),
        'not fit for Apple',
      ),
      (
        'a README of another version',
        () => desk.write(
          'saqlume.app/Contents/Resources/help/README.ru.md',
          'версия `1.2.2`.',
        ),
        'README.ru.md in the bundle does not say',
      ),
      (
        'the app refused by Apple',
        () => desk.write('answer-app.zip', '{"id":"one","status":"Invalid"}'),
        'the log of one',
      ),
      (
        'the app rejected by Apple',
        () => desk.write('answer-app.zip', '{"id":"one","status":"Rejected"}'),
        'the log of one',
      ),
      (
        'no word of Apple in time',
        () =>
            desk.write('answer-app.zip', '{"id":"one","status":"In Progress"}'),
        'In Progress, submission one',
      ),
      (
        'no answer at all',
        () => desk.write('answer-app.zip', ''),
        'no answer, submission unknown',
      ),
      (
        'a ticket that does not staple',
        () => desk.during('staple-saqlume.app', 'exit 65'),
        'could not be stapled to saqlume.app',
      ),
      (
        'a ticket that does not read back',
        () => desk.during('validate-saqlume.app', 'exit 65'),
        'the ticket in saqlume.app does not read back',
      ),
      (
        'a notarized bundle that does not verify',
        () => desk.during('verify--release', 'exit 1'),
        'the notarized bundle does not verify',
      ),
      (
        'no image from hdiutil',
        () => desk.during('hdiutil', 'exit 1'),
        'hdiutil could not create the image',
      ),
      (
        'an image that does not sign',
        () => desk.during('codesign', 'exit 1'),
        'the image could not be signed',
      ),
      (
        'the image refused by Apple',
        () => desk.write('answer-image.dmg', '{"id":"two","status":"Invalid"}'),
        'the log of two',
      ),
      (
        'an image Gatekeeper rejects',
        () => desk.during('spctl', 'exit 3'),
        'Gatekeeper rejects the image',
      ),
    ]) {
      test('$what leaves no file', () {
        prepare();
        final result = pack();
        expect(result.exitCode, 1);
        expect(result.stderr, contains(words));
        expect(desk.names('out'), isEmpty);
      });
    }

    test('without a profile Apple is not asked and there is no image', () {
      final result = pack(profile: null);
      expect(result.exitCode, 1);
      expect(result.stderr, contains('SAQLUME_NOTARY_PROFILE is not set'));
      expect(desk.calls, isEmpty);
      expect(desk.names('out'), isEmpty);
    });

    test('an image already there is left as it is', () {
      image.writeAsStringSync('given out');
      final result = pack();
      expect(result.exitCode, 1);
      expect(result.stderr, contains('is there already'));
      expect(desk.calls, isEmpty);
      expect(image.readAsStringSync(), 'given out');
    });

    test('a name taken while Apple was thinking is left as it is', () {
      desk.during('spctl', 'echo "another" >"${image.path}"');
      final result = pack();
      expect(result.exitCode, 1);
      expect(result.stderr, contains('appeared meanwhile'));
      expect(image.readAsStringSync(), 'another\n');
      expect(desk.names('out'), ['Saqlume-1.2.3.dmg']);
    });
  });

  group('release_mac.sh', () {
    const mine = '  1) AAAA "Developer ID Application: Case (TEAM)"';
    const everyday = '  2) BBBB "Apple Development: Case (OTHER)"';

    setUp(() {
      desk
        ..write('identities', '$mine\n$everyday\n')
        ..standIn('bin/security', r'''
case "$1" in
  find-identity) cat "$DESK/identities" ;;
  find-certificate) printf 'SHA-1 hash: CCCC\nold\nSHA-1 hash: AAAA\nmine\n' ;;
esac
''')
        ..standIn('bin/openssl', r'''
read -r certificate
[[ "$certificate" == mine ]] && echo "    organizationalUnitName    = TEAM"
''')
        ..standIn('bin/flutter', r'''
echo "flutter $*" >>"$DESK/calls"
env | grep '^FLUTTER_XCODE_' | sort >"$DESK/settings"
if [[ -e "$DESK/on-flutter" ]]; then source "$DESK/on-flutter"; fi
''')
        ..standIn(
          'scripts/package_dmg.sh',
          r'''echo "package $1 $2" >>"$DESK/calls"'''
              '\n',
        )
        ..commit();
    });

    ProcessResult release([String? profile = 'case']) => desk.run(
      'release_mac.sh',
      ['${desk.path}/tree-is-elsewhere.dmg'],
      {'SAQLUME_NOTARY_PROFILE': ?profile},
    );

    test('the identity is given to the build and to nothing else', () {
      final result = release();
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(desk.calls, [
        'history',
        'flutter build macos --release',
        'package build/macos/Build/Products/Release/saqlume.app '
            '${desk.path}/tree-is-elsewhere.dmg',
      ]);
      expect(File('${desk.path}/settings').readAsLinesSync(), [
        'FLUTTER_XCODE_CODE_SIGN_IDENTITY=AAAA',
        'FLUTTER_XCODE_CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO',
        'FLUTTER_XCODE_CODE_SIGN_STYLE=Manual',
        'FLUTTER_XCODE_DEVELOPMENT_TEAM=TEAM',
        'FLUTTER_XCODE_OTHER_CODE_SIGN_FLAGS=--timestamp',
        'FLUTTER_XCODE_SAQLUME_RELEASE_ENTITLEMENTS='
            'Runner/DeveloperID.entitlements',
      ]);
    });

    for (final (what, prepare, words) in <(String, void Function(), String)>[
      (
        'a tree with edits',
        () => desk.write('tree/edited', ''),
        'the tree has edits',
      ),
      (
        'no Developer ID',
        () => desk.write('identities', '$everyday\n'),
        'no valid «Developer ID Application» certificate',
      ),
      (
        'two Developer IDs',
        () => desk.write(
          'identities',
          '$mine\n${mine.replaceAll('AAAA', 'DDDD')}\n',
        ),
        'more than one',
      ),
      (
        'a profile Apple does not know',
        () => desk.during('history', 'exit 69'),
        'does not answer to the profile case',
      ),
    ]) {
      test('$what stops it before the build', () {
        prepare();
        final result = release();
        expect(result.exitCode, 1);
        expect(result.stderr, contains(words));
        expect(desk.calls, isNot(contains(startsWith('flutter'))));
      });
    }

    test('without a profile it stops before the build', () {
      expect(release(null).exitCode, 1);
      expect(desk.calls, isEmpty);
    });

    test('a failed build is not packed', () {
      desk.during('flutter', 'exit 65');
      final result = release();
      expect(result.exitCode, 1);
      expect(result.stderr, contains('the build failed'));
      expect(desk.calls, isNot(contains(startsWith('package'))));
    });
  });

  group('verify_bundle.sh', () {
    setUp(() {
      desk
        ..bundle()
        ..signed();
    });

    ProcessResult verify(String mode) =>
        desk.run('verify_bundle.sh', [desk.app, mode], const {});

    test('a signed bundle is fit for Apple, and not yet a release', () {
      final signed = verify('--signed');
      expect(signed.exitCode, 0, reason: '${signed.stdout}');
      expect(signed.stdout, contains('not yet notarized'));

      // Gatekeeper finds the ticket on the network; the bundle has none.
      desk.during('validate-saqlume.app', 'exit 65');
      final release = verify('--release');
      expect(release.exitCode, 1);
      expect(
        release.stdout,
        allOf(
          contains('1 check(s) failed'),
          contains('no ticket stapled'),
          contains('Gatekeeper accepts it'),
        ),
      );
    });

    test('what Apple or a stranger would trip on is named', () {
      desk
        ..write('archs', 'arm64')
        ..write('words-saqlume-hook', '''
Authority=Apple Development: Case (OTHER)
Signed Time=30 Dec 2026
TeamIdentifier=OTHER
''')
        ..write(
          'rights-SaqlumeHelper',
          '<key>com.apple.security.get-task-allow</key><true/>',
        )
        ..write(
          'rights-saqlume.app',
          '<key>com.apple.security.cs.disable-library-validation</key><true/>',
        );
      final result = verify('--signed');
      expect(result.exitCode, 1);
      expect(
        result.stdout,
        allOf([
          contains('Contents/MacOS/saqlume carries arm64, a release needs'),
          contains('saqlume-hook is not signed with a Developer ID'),
          contains('saqlume-hook is signed by another team than the app'),
          contains('saqlume-hook has no secure timestamp'),
          contains('SaqlumeHelper may be debugged by anyone'),
          contains('library validation is waived'),
          contains('no Apple events entitlement'),
        ]),
      );
    });
  });

  // The two files differ by the waiver alone: an ad-hoc release dies in dyld
  // without it, and a signed one must not carry it.
  test('the entitlements of the release', () {
    String rights(String name) =>
        File('macos/Runner/$name.entitlements').readAsStringSync();
    const events = '<key>com.apple.security.automation.apple-events</key>';
    const waiver =
        '<key>com.apple.security.cs.disable-library-validation</key>';
    expect(
      rights('DeveloperID'),
      allOf(contains(events), isNot(contains(waiver))),
    );
    expect(rights('Release'), allOf(contains(events), contains(waiver)));
    expect(
      File('macos/Runner.xcodeproj/project.pbxproj').readAsStringSync(),
      contains(r'CODE_SIGN_ENTITLEMENTS = "$(SAQLUME_RELEASE_ENTITLEMENTS)";'),
    );
    expect(
      File('macos/Runner/Configs/AppInfo.xcconfig').readAsStringSync(),
      contains('SAQLUME_RELEASE_ENTITLEMENTS = Runner/Release.entitlements'),
    );
  });
}

/// A folder with the scripts of the repository under `tree/`, stand-ins for
/// the programs they call under `tree/bin`, and what those wrote down.
class _Desk {
  _Desk() {
    write('calls', '');
    for (final script in ['release_mac', 'package_dmg', 'verify_bundle']) {
      final link = Link('$path/tree/scripts/$script.sh');
      link.parent.createSync(recursive: true);
      link.createSync(File('scripts/$script.sh').absolute.path);
    }
    // `on-<what>`, when the case gives one, is what happens during the call.
    standIn('bin/xcrun', r'''
last="${!#}"
case "$1 $2" in
  "notarytool submit") name="$(basename "$3")"; what=submit ;;
  "notarytool history") name=""; what=history ;;
  "notarytool log") echo "the log of $3"; exit ;;
  "stapler "*) name="$(basename "$last")"; what="$2" ;;
esac
echo "$what${name:+ $name}" >>"$DESK/calls"
if [[ -e "$DESK/on-$what${name:+-$name}" ]]; then source "$DESK/on-$what${name:+-$name}"; fi
if [[ "$what" == submit ]]; then
  cat "$DESK/answer-$name" 2>/dev/null || echo '{"id":"good","status":"Accepted"}'
fi
''');
    standIn('bin/hdiutil', r'''
while [[ "$1" != -srcfolder ]]; do shift; done
echo "hdiutil $(ls "$2" | tr '\n' ' ' | sed 's/ $//')" >>"$DESK/calls"
if [[ -e "$DESK/on-hdiutil" ]]; then source "$DESK/on-hdiutil"; fi
echo image >"${!#}"
''');
    standIn('bin/codesign', r'''
name="$(basename "${!#}")"
case "$*" in
  --sign*)
    echo "codesign ${*:1:$#-1}" >>"$DESK/calls"
    if [[ -e "$DESK/on-codesign" ]]; then source "$DESK/on-codesign"; fi
    ;;
  *--entitlements*)
    cat "$DESK/rights-$name" 2>/dev/null ||
      echo "<key>com.apple.security.automation.apple-events</key> <true/>"
    ;;
  *--verify*) ;;
  *)
    cat "$DESK/words-$name" 2>/dev/null >&2 || cat >&2 <<'END'
CodeDirectory v=20500 size=1 flags=0x10000(runtime) hashes=1+1
Authority=Developer ID Application: Case (TEAM)
Authority=Developer ID Certification Authority
Timestamp=30 Dec 2026
TeamIdentifier=TEAM
END
    ;;
esac
''');
    standIn('bin/spctl', r'''
echo "spctl $(basename "${!#}")" >>"$DESK/calls"
if [[ -e "$DESK/on-spctl" ]]; then source "$DESK/on-spctl"; fi
''');
  }

  final _folder = Directory.systemTemp.createTempSync('saqlume-release-');

  /// Resolved: `/var` is a link on macOS, and the scripts print real paths.
  late final String path = _folder.resolveSymbolicLinksSync();

  String get app => '$path/saqlume.app';

  List<String> get calls => File('$path/calls').readAsLinesSync();

  List<String> names(String folder) => [
    for (final entry in Directory('$path/$folder').listSync())
      entry.uri.pathSegments.lastWhere((segment) => segment.isNotEmpty),
  ];

  void write(String name, String text) => File('$path/$name')
    ..createSync(recursive: true)
    ..writeAsStringSync(text);

  void during(String what, String body) => write('on-$what', '$body\n');

  void standIn(String name, String body) {
    final link = Link('$path/tree/$name');
    link.parent.createSync(recursive: true);
    if (link.existsSync()) link.deleteSync();
    link.createSync(File('test/scripts/stand_in.sh').absolute.path);
    write('tree/$name.body', body);
  }

  /// An app of version 1.2.3, as far as the scripts look into one.
  void bundle() {
    write('saqlume.app/Contents/Info.plist', '''
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.saqlume.Saqlume</string>
<key>CFBundleExecutable</key><string>saqlume</string>
<key>CFBundleShortVersionString</key><string>1.2.3</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
''');
    const help = 'saqlume.app/Contents/Resources/help';
    write('$help/README.md', 'Pre-release, version `1.2.3`.');
    write('$help/README.ru.md', 'Предварительная версия `1.2.3`.');
  }

  /// The rest of the app, for the check of the bundle itself.
  void signed() {
    const contents = 'saqlume.app/Contents';
    write('$contents/Resources/install-lid-grant.sh', '');
    write('$contents/Library/LaunchAgents/com.saqlume.Saqlume.helper.plist', '''
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>Label</key><string>com.saqlume.Saqlume.helper</string>
<key>BundleProgram</key><string>Contents/MacOS/SaqlumeHelper</string>
</dict></plist>
''');
    for (final program in [
      'MacOS/saqlume',
      'MacOS/SaqlumeHelper',
      'Resources/bin/saqlume-hook',
      'Resources/bin/saqlume-mcp',
      'Resources/bin/saqlume-run',
    ]) {
      write('$contents/$program', '#!/bin/bash\nexec sleep 20\n');
      Process.runSync('chmod', ['755', '$path/$contents/$program']);
    }
    write('archs', 'x86_64 arm64');
    standIn('bin/file', 'echo "Mach-O universal binary"\n');
    standIn(
      'bin/lipo',
      r'cat "$DESK/archs"'
          '\n',
    );
  }

  /// The tree becomes a repository with nothing to commit.
  void commit() {
    for (final arguments in [
      ['init', '-q'],
      ['add', '-A'],
      [
        ...['-c', 'user.name=case', '-c', 'user.email=case@example.invalid'],
        ...['-c', 'commit.gpgsign=false', '-c', 'core.hooksPath=/dev/null'],
        ...['commit', '-q', '-m', 'start'],
      ],
    ]) {
      final result = Process.runSync(
        'git',
        arguments,
        workingDirectory: '$path/tree',
      );
      expect(result.exitCode, 0, reason: '${result.stderr}');
    }
  }

  ProcessResult run(
    String script,
    List<String> arguments,
    Map<String, String> environment,
  ) => Process.runSync(
    '/bin/bash',
    ['$path/tree/scripts/$script', ...arguments],
    environment: {
      ...Map.of(Platform.environment)..remove('SAQLUME_NOTARY_PROFILE'),
      'PATH': '$path/tree/bin:${Platform.environment['PATH']}',
      'DESK': path,
      ...environment,
    },
    includeParentEnvironment: false,
  );

  void dispose() => _folder.deleteSync(recursive: true);
}
