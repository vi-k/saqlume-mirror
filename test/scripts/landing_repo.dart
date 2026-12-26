import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A repository of a case's own for `scripts/land.sh` and `scripts/show.sh`:
/// the main checkout, a worktree for each branch, and stand-ins for `flutter`,
/// `swift` and the two restarts, which write down that they were called.
/// Nothing of the owner's window, helper or `main` is reached.
class LandingRepo {
  LandingRepo() {
    write('calls', '', into: root);
    // `on-<what>`, when the case gives one, is what happens during the call.
    for (final (name, what) in [('flutter', r'$1'), ('swift', 'swift')]) {
      write('bin/$name', '''
$_bash
echo "$what" >>"${root.path}/calls"
if [[ -e "${root.path}/on-$what" ]]; then source "${root.path}/on-$what"; fi
''', into: root);
    }
    // The code of each call is a line of `helper` or `window`, taken in turn,
    // 0 once they run out.
    String standIn(String name) =>
        '''
$_bash
echo "$name\${*:+ \$*}" >>"${root.path}/calls"
if [[ -e "${root.path}/on-$name" ]]; then source "${root.path}/on-$name"; fi
code="\$(sed -n 1p "${root.path}/$name" 2>/dev/null)"
sed 1d "${root.path}/$name" >"${root.path}/$name.rest" 2>/dev/null &&
  mv "${root.path}/$name.rest" "${root.path}/$name"
echo "log \${SAQLUME_APP_LOG:-none}" >>"${root.path}/$name.env"
exit "\${code:-0}"
''';
    write('bin/getconf', '$_bash\necho "${root.path}/tmp/"\n', into: root);
    write('scripts/restart-helper.sh', standIn('helper'));
    write('scripts/restart-app.sh', standIn('window'));
    for (final script in [
      'land.sh',
      'landing.sh',
      'show.sh',
      'native_inputs.sh',
    ]) {
      write('scripts/$script', File('scripts/$script').readAsStringSync());
    }
    for (final path in _inputs.keys) {
      write(path, '');
    }
    write(list, '${_inputs.values.join('\n')}\n');
    git(['init', '-q', '-b', 'main']);
    git(['config', 'user.name', 'case']);
    git(['config', 'user.email', 'case@example.invalid']);
    git(['config', 'core.hooksPath', '/dev/null']);
    git(['config', 'commit.gpgsign', 'false']);
    git(['add', '-A']);
    git(['commit', '-q', '-m', 'start']);
  }

  static const _bash = '#!/bin/bash';
  static const list = 'macos/Flutter/NativeInputs.xcfilelist';
  static const _inputs = {
    'native/Package.swift': r'$(SRCROOT)/../native/Package.swift',
    'native/Sources/One.swift': r'$(SRCROOT)/../native/Sources/One.swift',
    'scripts/build_native.sh': r'$(SRCROOT)/../scripts/build_native.sh',
    'scripts/install-lid-grant.sh':
        r'$(SRCROOT)/../scripts/install-lid-grant.sh',
    'scripts/agent-versions.sh': r'$(SRCROOT)/../scripts/agent-versions.sh',
    'macos/Runner/LaunchAgents/com.saqlume.Saqlume.helper.plist':
        r'$(SRCROOT)/Runner/LaunchAgents/com.saqlume.Saqlume.helper.plist',
  };

  final Directory root = Directory(
    Directory.systemTemp.createTempSync('landing-').resolveSymbolicLinksSync(),
  );

  /// The main checkout.
  late final Directory copy = Directory('${root.path}/copy')..createSync();

  /// The worktree of [branch].
  Directory copyOf(String branch) =>
      Directory('${root.path}/copies/${branch.replaceAll('/', '-')}');

  void dispose() => root.deleteSync(recursive: true);

  String read(String path) => File('${root.path}/$path').readAsStringSync();

  void write(String path, String text, {Directory? into}) {
    final file = File('${(into ?? copy).path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
    if (text.startsWith('#!')) Process.runSync('chmod', ['+x', file.path]);
  }

  /// What the stand-in of [what] does while it runs, in bash.
  void during(String what, String body) => write('on-$what', body, into: root);

  String git(List<String> arguments, {Directory? into}) {
    final result = Process.runSync('git', [
      '-C',
      (into ?? copy).path,
      ...arguments,
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    return (result.stdout as String).trim();
  }

  String at(String ref) => git(['rev-parse', ref]);

  void commit(String message, Map<String, String> files, {Directory? into}) {
    files.forEach((path, text) => write(path, text, into: into));
    git(['add', '-A'], into: into);
    git(['commit', '-q', '-m', message], into: into);
  }

  /// Commits [files] on [name], made from `main`, in a worktree of its own.
  void branch(String name, Map<String, String> files) {
    git(['worktree', 'add', '-q', '-b', name, copyOf(name).path, 'main']);
    commit(name, files, into: copyOf(name));
  }

  Map<String, String> get environment => {
    'PATH': '${root.path}/bin:/usr/bin:/bin:/usr/sbin:/sbin',
    'SAQLUME_SHOW_WAIT': '0',
    'SAQLUME_LANDING_WAIT': '0',
    'SAQLUME_APP_LOG': '',
  };

  ProcessResult run(String script, List<String> arguments) => Process.runSync(
    '/bin/bash',
    ['${copy.path}/scripts/$script', ...arguments],
    workingDirectory: copy.path,
    environment: environment,
  );

  /// Starts [script] with a minute to wait for the locks.
  Future<LandingRun> start(
    String script,
    List<String> arguments, {
    String wait = '60',
  }) async {
    final run = LandingRun(
      await Process.start(
        '/bin/bash',
        ['${copy.path}/scripts/$script', ...arguments],
        workingDirectory: copy.path,
        environment: {
          ...environment,
          'SAQLUME_SHOW_WAIT': wait,
          'SAQLUME_LANDING_WAIT': wait,
        },
      ),
    );
    // A case that failed half-way leaves it waiting at a gate.
    addTearDown(run.process.kill);
    return run;
  }

  List<String> get calls =>
      read('calls').split('\n').where((line) => line.isNotEmpty).toList();

  bool exists(String path) =>
      FileSystemEntity.typeSync('${root.path}/$path') !=
      FileSystemEntityType.notFound;

  /// The locks taken now.
  List<String> get locks => [
    for (final lock in ['saqlume-show.lock', 'saqlume-window.lock'])
      if (exists('copy/.git/$lock')) lock,
  ];

  /// Bash that says it is at [name] and stays there till [open] is called.
  String gate(String name) =>
      '''
touch "${root.path}/at-$name"
until [[ -e "${root.path}/open-$name" ]]; do sleep 0.05; done
''';

  Future<void> reached(String name) => until(() => exists('at-$name'));

  void open(String name) => write('open-$name', '', into: root);

  /// Bash that commits a file to `main` past every lock and ends the call with
  /// [code], once.
  String mergePast(String file, {int code = 0}) =>
      '''
if [[ ! -e "${root.path}/moved" ]]; then
  touch "${root.path}/moved"
  mkdir -p "\$(dirname "${copy.path}/$file")"
  echo past >"${copy.path}/$file"
  git -C "${copy.path}" add "$file"
  git -C "${copy.path}" commit -q -m past
  exit $code
fi
''';
}

/// A script under way, its output read as it comes.
class LandingRun {
  LandingRun(this.process) {
    for (final stream in [process.stdout, process.stderr]) {
      stream.transform(systemEncoding.decoder).listen(_output.write);
    }
  }

  final Process process;
  final _output = StringBuffer();

  String get output => '$_output';

  Future<void> says(String text) => until(() => output.contains(text));
}

/// Waits for [done], and fails after a minute without it.
Future<void> until(bool Function() done) async {
  final watch = Stopwatch()..start();
  while (!done()) {
    if (watch.elapsed > const Duration(minutes: 1)) {
      fail('it did not come in a minute');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}
