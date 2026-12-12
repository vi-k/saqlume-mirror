import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// How `scripts/restart-app.sh` tells the copies of its bundle (task 259).
/// The script itself is not run: it would quit the owner's window. Its
/// `cps`, `command_of`, `runs`, `gone` and `copies` are taken out of it into a bash of the case's
/// own, beside made-up copies — `sleep` started under the program's path by
/// `exec -a` — in a folder of the case's own.
void main() {
  final script = File('scripts/restart-app.sh').absolute.path;
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('restart-app-'));
  tearDown(() => root.deleteSync(recursive: true));

  /// Runs [body] with the script's functions for the bundle at [bundle],
  /// and the copies of [started] programs alive for three seconds, their
  /// pids in `$P0`, `$P1`.
  Future<String> probe(
    String bundle,
    List<String> started,
    String body, {
    Map<String, String>? environment,
  }) async {
    for (final path in [bundle, ...started]) {
      Directory('${root.path}/$path/Contents/MacOS')
          .createSync(recursive: true);
    }
    final starts = [
      for (final (i, path) in started.indexed)
        '(exec -a "\$(cd "${root.path}/$path" && pwd -P)/Contents/MacOS/saqlume"'
            ' sleep 3) & P$i=\$!',
    ].join('\n');
    final result = await Process.run('/bin/bash', [
      '-c',
      '''
set -euo pipefail
BUNDLE="\$(cd "${root.path}/$bundle" && pwd -P)"
eval "\$(sed -n '/^PROGRAM=/p;/^cps() {/,/^}/p;/^command_of() {/,/^}/p;/^runs() {/,/^}/p;/^gone() {/,/^}/p;/^copies() {/,/^}/p' "$script")"
$starts
sleep 0.3
$body
kill \$(jobs -p) 2>/dev/null || true
''',
    ], environment: environment);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    return (result.stdout as String).trim();
  }

  // `pgrep -f` took the path for a pattern: the brackets made a class of
  // letters, and the copy went unseen.
  test('a bundle whose path a pattern would misread finds its copy', () async {
    final out = await probe('Saqlume [Debug].app', [
      'Saqlume [Debug].app',
    ], r'[[ "$(copies)" == "$P0" ]] && echo found');
    expect(out, 'found');
  });

  // The dot of `.app` matched any letter.
  test('a look-alike path is not a copy', () async {
    final out = await probe('Saqlume.app', [
      'SaqlumeXapp',
    ], r'[[ -z "$(copies)" ]] && echo none');
    expect(out, 'none');
  });

  // The pid of a copy that went is given to the next process: whatever runs
  // under it now is not the window, and no signal goes to it.
  test('a pid that is not a copy of the bundle is gone', () async {
    final out = await probe(
      'Saqlume.app',
      ['Saqlume.app'],
      r'''
line="$(command_of "$P0")"
runs "$P0" "$line" && echo runs
gone "$P0" 1 "$line" || echo "not gone in 1 s"
runs $$ "$line" || echo "this shell runs another line"
gone $$ 1 "$line" && echo "this shell is gone"
gone "$P0" 5 "$line" && echo "gone in 5 s"
''',
    );
    expect(
      out,
      'runs\nnot gone in 1 s\nthis shell runs another line\n'
      'this shell is gone\ngone in 5 s',
    );
  });

  // The window holds the lock whatever bundle it came from: it is waited for
  // by its own command line, not by the program of the bundle launched.
  test('a window of another bundle is waited for', () async {
    final out = await probe('Saqlume.app', [
      'Other/Saqlume.app',
    ], r'gone "$P0" 1 "$(command_of "$P0")" || echo "not gone in 1 s"');
    expect(out, 'not gone in 1 s');
  });

  // In the C locale `ps` wrote the Cyrillic bytes as `M-…`.
  test('a Cyrillic path is found in the C locale', () async {
    final out = await probe(
      'Сборки/Saqlume.app',
      ['Сборки/Saqlume.app'],
      r'[[ "$(copies)" == "$P0" ]] && echo found',
      environment: {'LC_ALL': 'C'},
    );
    expect(out, 'found');
  });
}
