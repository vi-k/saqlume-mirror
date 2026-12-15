import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `scripts/show.sh` on a repository of the case's own (tasks 348 and 350).
/// The build and the two restarts are stand-ins that write down that they were
/// called and say the code the case gives them: nothing of the owner's window,
/// helper or `main` is reached.
void main() {
  const list = 'macos/Flutter/NativeInputs.xcfilelist';
  late Directory root;
  late Directory copy;

  String read(String path) => File('${root.path}/$path').readAsStringSync();

  void write(String path, String text, {Directory? into}) {
    final file = File('${(into ?? copy).path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
    if (text.startsWith('#!')) Process.runSync('chmod', ['+x', file.path]);
  }

  String git(List<String> arguments) {
    final result = Process.runSync('git', [
      '-C',
      copy.path,
      '-c',
      'user.name=case',
      '-c',
      'user.email=case@example.invalid',
      '-c',
      'core.hooksPath=/dev/null',
      ...arguments,
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    return (result.stdout as String).trim();
  }

  /// Commits [files] on [branch], made from `main`, and goes back to `main`.
  void branch(String branch, Map<String, String> files) {
    git(['checkout', '-q', '-b', branch, 'main']);
    files.forEach(write);
    git(['add', '-A']);
    git(['commit', '-q', '-m', branch]);
    git(['checkout', '-q', 'main']);
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('show-');
    addTearDown(() => root.deleteSync(recursive: true));
    copy = Directory('${root.path}/copy')..createSync();
    write('calls', '', into: root);
    const bash = '#!/bin/bash';
    // The build: what is on PATH first.
    write(
      'bin/flutter',
      '$bash\necho "build" >>"${root.path}/calls"\n',
      into: root,
    );
    // The code of each call is a line of `helper` or `window`, taken in turn,
    // 0 once they run out.
    String standIn(String name) =>
        '''
$bash
echo "$name\${*:+ \$*}" >>"${root.path}/calls"
code="\$(sed -n 1p "${root.path}/$name" 2>/dev/null)"
sed 1d "${root.path}/$name" >"${root.path}/$name.rest" 2>/dev/null &&
  mv "${root.path}/$name.rest" "${root.path}/$name"
echo "log \${SAQLUME_APP_LOG:-none}" >>"${root.path}/$name.env"
exit "\${code:-0}"
''';
    write('bin/getconf', '$bash\necho "${root.path}/tmp/"\n', into: root);
    write('scripts/restart-helper.sh', standIn('helper'));
    write('scripts/restart-app.sh', standIn('window'));
    for (final script in ['show.sh', 'native_inputs.sh']) {
      final file = File('scripts/$script');
      if (file.existsSync()) write('scripts/$script', file.readAsStringSync());
    }
    const inputs = {
      'native/Package.swift': r'$(SRCROOT)/../native/Package.swift',
      'native/Sources/One.swift': r'$(SRCROOT)/../native/Sources/One.swift',
      'scripts/build_native.sh': r'$(SRCROOT)/../scripts/build_native.sh',
      'scripts/install-lid-grant.sh':
          r'$(SRCROOT)/../scripts/install-lid-grant.sh',
      'scripts/agent-versions.sh': r'$(SRCROOT)/../scripts/agent-versions.sh',
      'macos/Runner/LaunchAgents/com.saqlume.Saqlume.helper.plist':
          r'$(SRCROOT)/Runner/LaunchAgents/com.saqlume.Saqlume.helper.plist',
    };
    for (final path in inputs.keys) {
      write(path, '');
    }
    write(list, '${inputs.values.join('\n')}\n');
    git(['init', '-q', '-b', 'main']);
    git(['add', '-A']);
    git(['commit', '-q', '-m', 'start']);
  });

  ProcessResult show([List<String> arguments = const []]) => Process.runSync(
    '/bin/bash',
    ['${copy.path}/scripts/show.sh', ...arguments],
    workingDirectory: copy.path,
    environment: {
      'PATH': '${root.path}/bin:/usr/bin:/bin:/usr/sbin:/sbin',
      'SAQLUME_SHOW_WAIT': '0',
      'SAQLUME_APP_LOG': '',
    },
  );

  List<String> calls() =>
      read('calls').split('\n').where((line) => line.isNotEmpty).toList();

  test('a branch is merged, built and shown', () {
    branch('whole', {'lib/new.dart': 'new'});
    final result = show(['whole']);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(calls(), ['build', 'helper', 'window', 'helper --register']);
    expect(git(['rev-parse', 'main']), git(['rev-parse', 'whole']));
  });

  group('the list of the helper inputs (task 350)', () {
    test('a file missing from it stops the show before the merge', () {
      branch('forgot', {'native/Sources/New.swift': 'new'});
      final before = git(['rev-parse', 'main']);
      final result = show(['forgot']);
      expect(result.exitCode, 8, reason: '${result.stderr}');
      expect(
        result.stderr,
        allOf(
          contains('missing: native/Sources/New.swift; add to $list'),
          contains(r'  $(SRCROOT)/../native/Sources/New.swift'),
          contains('not shown: forgot is neither merged nor built'),
        ),
      );
      expect(git(['rev-parse', 'main']), before);
      expect(calls(), isEmpty);
      // The next show does not wait for this one.
      expect(
        Directory('${copy.path}/.git/saqlume-show.lock').existsSync(),
        isFalse,
      );
    });

    test('a file it names that is gone stops the show too', () {
      git(['checkout', '-q', '-b', 'removed', 'main']);
      git(['rm', '-q', 'native/Sources/One.swift']);
      git(['commit', '-q', '-m', 'removed']);
      git(['checkout', '-q', 'main']);
      final result = show(['removed']);
      expect(result.exitCode, 8, reason: '${result.stderr}');
      expect(
        result.stderr,
        contains('gone: native/Sources/One.swift is not there; remove line 2'),
      );
      expect(calls(), isEmpty);
    });

    // What is built is `main`, not the tree the branch had when it was merged.
    test('a branch merged before is judged by the main that is built', () {
      branch('merged', {'lib/new.dart': 'new'});
      git(['merge', '-q', '--ff-only', 'merged']);
      write('native/Sources/New.swift', 'new');
      git(['add', '-A']);
      git(['commit', '-q', '-m', 'forgot']);
      final result = show(['merged']);
      expect(result.exitCode, 8, reason: '${result.stderr}');
      expect(
        result.stderr,
        allOf(
          contains('in main:'),
          contains('missing: native/Sources/New.swift; add to $list'),
          contains('not shown: main, which already has merged, is not built'),
        ),
      );
      expect(calls(), isEmpty);
    });

    test('a branch that mends the list of main is shown', () {
      write('native/Sources/New.swift', 'new');
      git(['add', '-A']);
      git(['commit', '-q', '-m', 'forgot']);
      // `main` itself is not built while its list is short.
      expect(show().exitCode, 8);
      expect(calls(), isEmpty);

      branch('mended', {
        list:
            '${File('${copy.path}/$list').readAsStringSync()}'
            r'$(SRCROOT)/../native/Sources/New.swift',
      });
      final result = show(['mended']);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(calls(), ['build', 'helper', 'window', 'helper --register']);
    });
  });

  // Task 348: the helper launchd brings up is looked at after the window, and
  // the window is what can register it again.
  group('the helper of the build shown', () {
    test('the window output goes to a file the registration reads', () {
      expect(show().exitCode, 0);
      final log = 'log ${root.path}/tmp/com.saqlume.Saqlume.window.log';
      expect(read('window.env').trim(), log);
      expect(read('helper.env').trim().split('\n'), [log, log]);
    });

    // 2 and 4 were passed over in silence: none runs, or another copy's.
    for (final code in [1, 2, 3, 4]) {
      test('a helper that is not right ($code) is mended by the window', () {
        write('helper', '$code\n0\n', into: root);
        final result = show();
        expect(result.exitCode, 0, reason: '${result.stderr}');
        expect(calls(), ['build', 'helper', 'window', 'helper --register']);
      });

      test('a helper that stays not right ($code) is code 7', () {
        write('helper', '$code\n$code\n', into: root);
        expect(show().exitCode, 7);
      });
    }

    test('a window the owner kept is asked to register it too', () {
      write('helper', '2\n0\n', into: root);
      write('window', '3\n', into: root);
      expect(show().exitCode, 3);
      expect(calls(), ['build', 'helper', 'window', 'helper --register']);
    });

    test('a window the owner kept is let be when the helper is right', () {
      write('window', '3\n', into: root);
      expect(show().exitCode, 3);
      expect(calls(), ['build', 'helper', 'window']);
    });
  });
}
