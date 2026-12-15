import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// `scripts/restart-helper.sh` (task 348) in a made-up world: every command it
/// asks or tells the Mac with — `launchctl`, `codesign`, `lsof`, `getconf`,
/// `python3`, `sleep` — is a stand-in first on PATH that reads and changes the
/// files of the case's own folder. The owner's helper and window are not
/// reached.
///
/// A process of the world is a pair of files: `exe.<pid>`, the program it
/// runs, and `hash.<pid>`, its CDHash. `job` is the service: there when
/// registered, the pid in it when it runs.
void main() {
  late Directory root;
  late String bundle;
  late String other;

  void write(String path, String text) => File('${root.path}/$path')
    ..createSync(recursive: true)
    ..writeAsStringSync(text);

  void command(String name, String body) {
    write('bin/$name', '#!/bin/bash\nW="${root.path}"\n$body');
    Process.runSync('chmod', ['+x', '${root.path}/bin/$name']);
  }

  void process(int pid, String program, [String hash = '']) {
    write('exe.$pid', program);
    write('hash.$pid', hash);
  }

  String helperOf(String bundle) => '$bundle/Contents/MacOS/SaqlumeHelper';

  /// The helper launchd runs: [pid] of [hash], this bundle's unless said.
  void helper(int pid, String hash, {String? of}) {
    process(pid, helperOf(of ?? bundle), hash);
    write('job', '$pid');
  }

  void window(String of) {
    process(500, '$of/Contents/MacOS/saqlume');
    write('tmp/com.saqlume.Saqlume.app.lock', '500\n');
  }

  /// What the world does when the helper of [pid] and [hash] comes up.
  String comesUp(int pid, String hash, {String? of}) =>
      'printf %s "${helperOf(of ?? bundle)}" >"\$W/exe.$pid"\n'
      'printf %s "$hash" >"\$W/hash.$pid"\n'
      'printf %s $pid >"\$W/job"\n';

  setUp(() {
    root = Directory(
      Directory.systemTemp
          .createTempSync('restart-helper-')
          .resolveSymbolicLinksSync(),
    );
    addTearDown(() => root.deleteSync(recursive: true));
    bundle = '${root.path}/main/saqlume.app';
    other = '${root.path}/epic/saqlume.app';
    for (final path in ['main', 'epic']) {
      write('$path/saqlume.app/Contents/MacOS/SaqlumeHelper', '');
      Process.runSync('chmod', [
        '+x',
        '${root.path}/$path/saqlume.app/Contents/MacOS/SaqlumeHelper',
      ]);
    }
    write('calls', '');
    write('on_kickstart', '');
    write('on_register', '');
    write('signature', 'Authority=Apple Development');
    command('sleep', '');
    command('getconf', 'echo "\$W/tmp/"\n');
    command('launchctl', r'''
case "$1" in
print)
  [[ -f "$W/job" ]] || exit 113
  printf 'service = {\n'
  [[ ! -s "$W/job" ]] || printf '\tpid = %s\n' "$(cat "$W/job")"
  printf '}\n'
  ;;
kickstart) echo kickstart >>"$W/calls"; source "$W/on_kickstart" ;;
bootout) echo bootout >>"$W/calls"; rm "$W/job" ;;
*) echo "launchctl $*" >>"$W/calls"; exit 1 ;;
esac
''');
    command('lsof', r'''
while (($#)); do
  case "$1" in -p) pid="$2"; shift ;; -Fn) names=1 ;; esac
  shift
done
[[ -f "$W/exe.$pid" ]] || exit 1
if ((${names:-0})); then printf 'p%s\nftxt\nn%s\n' "$pid" "$(cat "$W/exe.$pid")"
else echo "$pid"; fi
''');
    command('codesign', r'''
last="${!#}"
case "$last" in
+*) echo "CDHash=$(cat "$W/hash.${last#+}")" >&2 ;;
*/SaqlumeHelper) echo "CDHash=new" >&2 ;;
*) cat "$W/signature" >&2 ;;
esac
''');
    command('python3', r'''
case "$1" in
*/saqlume-ask.py) [[ ! -f "$W/mute" ]] ;;
*/register-helper.py)
  echo "register${2:+ $2}" >>"$W/calls"
  if [[ -f "$W/no_vm" ]]; then echo "no Dart VM answers" >&2; exit 1; fi
  [[ "${2:-}" == --check ]] || source "$W/on_register"
  ;;
esac
''');
  });

  ProcessResult run([List<String> flags = const []]) => Process.runSync(
    '/bin/bash',
    [File('scripts/restart-helper.sh').absolute.path, ...flags, bundle],
    environment: {
      'PATH': '${root.path}/bin:/usr/bin:/bin:/usr/sbin:/sbin',
      'SAQLUME_HELPER_WAIT': '1',
      'SAQLUME_REGISTER_WAIT': '1',
    },
  );

  List<String> calls() => const LineSplitter().convert(
    File('${root.path}/calls').readAsStringSync(),
  );

  const button = 'press «Настройки → Служба helper → Зарегистрировать helper»';

  group('before the window is restarted', () {
    test('a helper of this build is left alone', () {
      window(bundle);
      helper(10, 'new');
      final result = run();
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(calls(), isEmpty);
    });

    test('the build before is restarted under its own window', () {
      window(bundle);
      helper(10, 'old');
      write('on_kickstart', comesUp(11, 'new'));
      final result = run();
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stdout, contains('pid 11 runs this build and answers'));
      expect(calls(), ['kickstart']);
    });

    // What happened on 2026-12-15: the kickstart took the helper of the copy
    // whose window was up.
    test('nothing is restarted under the window of another copy', () {
      window(other);
      helper(10, 'old');
      write('on_kickstart', comesUp(11, 'adhoc', of: other));
      final result = run();
      expect(result.exitCode, 3);
      expect(result.stderr, contains('could take the helper of another copy'));
      expect(result.stderr, contains('pid 10 still runs the build before'));
      expect(calls(), isEmpty);
    });

    test('a restart that brought up another copy is called that', () {
      window(bundle);
      helper(10, 'old');
      write('on_kickstart', comesUp(11, 'adhoc', of: other));
      final result = run();
      expect(result.exitCode, 4);
      expect(
        result.stderr,
        contains('pid 11 runs another copy: ${helperOf(other)}'),
      );
    });

    test('a restart that left none is called that', () {
      window(bundle);
      helper(10, 'old');
      write('on_kickstart', ': >"\$W/job"\n');
      final result = run();
      expect(result.exitCode, 2);
      expect(result.stderr, contains('not running, though it is registered'));
    });

    test('an ad-hoc build is not restarted', () {
      window(bundle);
      helper(10, 'old');
      write('signature', 'Signature=adhoc');
      final result = run();
      expect(result.exitCode, 3);
      expect(result.stderr, contains('signed ad-hoc'));
      expect(calls(), isEmpty);
    });
  });

  group('--register, once the window is restarted', () {
    const registered = ['register --check', 'bootout', 'register'];

    test('a helper of this build that answers is left alone', () {
      window(bundle);
      helper(10, 'new');
      expect(run(['--register']).exitCode, 0);
      expect(calls(), isEmpty);
    });

    test('another copy is taken down and this one registered', () {
      window(bundle);
      helper(10, 'adhoc', of: other);
      write('on_register', comesUp(12, 'new'));
      final result = run(['--register']);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stdout, contains('pid 12 runs this build and answers'));
      expect(calls(), registered);
    });

    test('a service with no process is taken down and registered', () {
      window(bundle);
      write('job', '');
      write('on_register', comesUp(12, 'new'));
      expect(run(['--register']).exitCode, 0);
      expect(calls(), registered);
    });

    test('no service at all is registered', () {
      window(bundle);
      write('on_register', comesUp(12, 'new'));
      expect(run(['--register']).exitCode, 0);
      expect(calls(), ['register --check', 'register']);
    });

    test('a registration that did not help says what runs and the button', () {
      window(bundle);
      helper(10, 'old');
      for (final (world, code, words) in [
        ('', 2, 'not running and not registered'),
        (': >"\$W/job"\n', 2, 'not running, though it is registered'),
        (comesUp(12, 'old'), 3, 'pid 12 still runs the build before'),
        (
          comesUp(13, 'adhoc', of: other),
          4,
          'pid 13 runs another copy: ${helperOf(other)}',
        ),
      ]) {
        write('on_register', world);
        final result = run(['--register']);
        expect(result.exitCode, code, reason: '${result.stderr}');
        expect(result.stderr, contains(words));
        expect(result.stderr, contains(button));
      }
    });

    test('a helper that does not answer is not taken for a working one', () {
      window(bundle);
      helper(10, 'new');
      write('mute', '');
      write('on_register', comesUp(12, 'new'));
      final result = run(['--register']);
      expect(result.exitCode, 1);
      expect(result.stderr, contains('runs this build but does not answer'));
      expect(result.stderr, contains(button));
    });

    // The helper that runs is better than none.
    test('nothing is taken down when the window cannot be asked', () {
      window(bundle);
      helper(10, 'adhoc', of: other);
      write('no_vm', '');
      final result = run(['--register']);
      expect(result.exitCode, 4);
      expect(result.stderr, contains('no Dart VM answers'));
      expect(result.stderr, contains(button));
      expect(calls(), ['register --check']);
    });

    // Its button would register its own helper.
    test('the window of another copy is not asked', () {
      window(other);
      helper(10, 'old');
      final result = run(['--register']);
      expect(result.exitCode, 3);
      expect(
        result.stderr,
        contains('quit the window of $other if it is up, open $bundle'),
      );
      expect(calls(), isEmpty);
    });
  });
}
