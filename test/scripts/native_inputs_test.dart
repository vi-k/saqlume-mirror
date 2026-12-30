import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `scripts/native_inputs.sh` (task 350) on a repository of the case's own:
/// a copy of the script, a list of inputs and the files it names.
void main() {
  const list = 'macos/Flutter/NativeInputs.xcfilelist';
  const listed = {
    'native/Package.swift': r'$(SRCROOT)/../native/Package.swift',
    'native/Sources/Core/One.swift':
        r'$(SRCROOT)/../native/Sources/Core/One.swift',
    'native/Sources/Core/Two.sql': r'$(SRCROOT)/../native/Sources/Core/Two.sql',
    'scripts/build_native.sh': r'$(SRCROOT)/../scripts/build_native.sh',
    'scripts/install-lid-grant.sh':
        r'$(SRCROOT)/../scripts/install-lid-grant.sh',
    'scripts/agent-versions.sh': r'$(SRCROOT)/../scripts/agent-versions.sh',
    'README.md': r'$(SRCROOT)/../README.md',
    'README.ru.md': r'$(SRCROOT)/../README.ru.md',
    'macos/Runner/LaunchAgents/com.saqlume.Saqlume.helper.plist':
        r'$(SRCROOT)/Runner/LaunchAgents/com.saqlume.Saqlume.helper.plist',
  };
  late Directory root;

  void write(String path, [String text = '']) => File('${root.path}/$path')
    ..createSync(recursive: true)
    ..writeAsStringSync(text);

  void git(List<String> arguments) {
    final result = Process.runSync('git', [
      '-C',
      root.path,
      '-c',
      'user.name=case',
      '-c',
      'user.email=case@example.invalid',
      '-c',
      'core.hooksPath=/dev/null',
      ...arguments,
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
  }

  ProcessResult check([List<String> arguments = const []]) => Process.runSync(
    '/bin/bash',
    ['${root.path}/scripts/native_inputs.sh', ...arguments],
  );

  setUp(() {
    root = Directory.systemTemp.createTempSync('native-inputs-');
    addTearDown(() => root.deleteSync(recursive: true));
    listed.keys.forEach(write);
    write(list, '${listed.values.join('\n')}\n');
    write(
      'scripts/native_inputs.sh',
      File('scripts/native_inputs.sh').readAsStringSync(),
    );
    git(['init', '-q', '-b', 'main']);
    git(['add', '-A']);
    git(['commit', '-q', '-m', 'whole']);
  });

  test('a whole list passes without a word', () {
    for (final arguments in [
      <String>[],
      ['main'],
    ]) {
      final result = check(arguments);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect('${result.stdout}${result.stderr}', isEmpty);
    }
  });

  test('a file that is not in the list is named with the line to add', () {
    write('native/Sources/Core/Deep/New File.swift');
    final result = check();
    expect(result.exitCode, 1);
    expect(
      result.stderr,
      contains(
        'missing: native/Sources/Core/Deep/New File.swift; add to $list '
        'the line\n'
        r'  $(SRCROOT)/../native/Sources/Core/Deep/New File.swift',
      ),
    );
  });

  test('what the phase reads beside the sources is asked for too', () {
    write(
      list,
      listed.values.where((line) => !line.contains('LaunchAgents')).join('\n'),
    );
    final result = check();
    expect(result.exitCode, 1);
    expect(
      result.stderr,
      contains(
        r'  $(SRCROOT)/Runner/LaunchAgents/com.saqlume.Saqlume.helper.plist',
      ),
    );
  });

  test('an entry whose file is gone is named with its line', () {
    File('${root.path}/native/Sources/Core/One.swift').deleteSync();
    final result = check();
    expect(result.exitCode, 1);
    expect(
      result.stderr,
      contains(
        'gone: native/Sources/Core/One.swift is not there; '
        'remove line 2 of $list',
      ),
    );
  });

  // The old check looked for the path anywhere in the list: `One.swift` was
  // found in the line of `One.swift.bak`.
  test('a path that only starts like a listed one is missing', () {
    write(
      list,
      File('${root.path}/$list')
          .readAsStringSync()
          .replaceFirst('One.swift', 'One.swift.bak'),
    );
    final result = check();
    expect(result.exitCode, 1);
    expect(result.stderr, contains('missing: native/Sources/Core/One.swift;'));
    expect(
      result.stderr,
      contains('gone: native/Sources/Core/One.swift.bak is not there'),
    );
  });

  test('a branch is judged by its own tree, not by what is checked out', () {
    git(['checkout', '-q', '-b', 'forgot']);
    write('native/Sources/Core/New.swift');
    git(['add', '-A']);
    git(['commit', '-q', '-m', 'forgot']);
    git(['checkout', '-q', 'main']);

    expect(check().exitCode, 0);
    expect(check(['main']).exitCode, 0);
    final result = check(['forgot']);
    expect(result.exitCode, 1);
    expect(result.stderr, contains('New.swift'));
    expect(result.stderr, contains('in forgot'));
  });

  test('a branch that is not there is not taken for a whole list', () {
    final result = check(['nosuch']);
    expect(result.exitCode, 2);
    expect(result.stderr, contains('cannot read the tree of nosuch'));
  });
}
