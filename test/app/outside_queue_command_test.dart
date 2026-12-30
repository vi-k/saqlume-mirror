@TestOn('mac-os || linux')
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/agents/desk/run_book.dart' show spawnRun;
import 'package:saqlume/app/outside_queue_command.dart';

/// Real processes: what stands here is what the shell and the system do.
void main() {
  late Directory folder;

  setUp(() => folder = Directory.systemTemp.createTempSync('outside-command'));
  tearDown(() => folder.deleteSync(recursive: true));

  OutsideCommand start(
    String line, {
    Duration patience = const Duration(seconds: 20),
    Duration mercy = const Duration(milliseconds: 400),
  }) => OutsideCommand.start(
    line,
    environment: {'PATH': '/usr/bin:/bin', 'HOME': folder.path},
    folder: folder.path,
    patience: patience,
    mercy: mercy,
    drain: const Duration(milliseconds: 300),
  );

  /// Whether a process that keeps [mark] among its words lives.
  Future<bool> lives(String mark) async {
    final all = await Process.run('/bin/ps', ['-axo', 'command']);
    return '${all.stdout}'
        .split('\n')
        .any((line) => line.contains(mark) && !line.contains('/bin/ps'));
  }

  /// A sleep nobody else sleeps, to look for.
  var next = 0;
  String mark() => '3${pid % 100000}.${++next}';

  for (final (line, code, trouble) in [
    ('echo out', 0, null),
    ('echo why >&2; exit 1', 1, 'why'),
    ('echo first >&2; echo; echo " last  " >&2; echo >&2; exit 3', 3, 'last'),
    ('exit 75', 75, null),
    ('exit 255', 255, null),
    (r'kill -SEGV $$', 139, null),
  ]) {
    test('«$line» is told as it ended', () async {
      final said = await start(line).said as OutsideEnded;
      expect(said.code, code);
      expect(said.trouble, trouble);
    });
  }

  // bash says «child setpgid (…): Operation not permitted» before the group's
  // number once in some two hundred starts on a busy Mac: the number was then
  // taken for the command's own words, and the stop reached the shell alone
  // (task 629).
  test(
    'what the shell says of itself hides neither the number nor the '
    'command from a stop',
    () async {
      OutsideCommand loud(String line) => OutsideCommand.start(
        line,
        environment: {'PATH': '/usr/bin:/bin'},
        folder: folder.path,
        mercy: const Duration(milliseconds: 400),
        drain: const Duration(milliseconds: 300),
        linux: false,
        spawn:
            (
              program,
              arguments, {
              required workingDirectory,
              required environment,
            }) {
              final [flag, script, ...rest] = arguments;
              expect(script, contains('set -m;'));
              return spawnRun(
                program,
                [
                  flag,
                  script.replaceFirst(
                    'set -m;',
                    'set -m; echo child setpgid >&2;',
                  ),
                  ...rest,
                ],
                workingDirectory: workingDirectory,
                environment: environment,
              );
            },
      );
      final said = await loud('exit 1').said as OutsideEnded;
      expect(said.code, 1);
      expect(said.trouble, isNull);

      final sleeping = mark();
      final command = loud('sleep $sleeping; echo');
      while (!await lives('sleep $sleeping')) {}
      await command.stop();
      await command.gone;
      expect(await lives('sleep $sleeping'), isFalse);
    },
    testOn: 'mac-os',
    tags: 'macos',
  );

  // Linux starts it by `setsid`, which this Mac has not: without it the
  // command is the process itself all the same, and its signal comes bare.
  test('a signal is told by the same code on Linux', () async {
    final command = OutsideCommand.start(
      r'kill -SEGV $$',
      environment: {'PATH': '/usr/bin:/bin'},
      folder: folder.path,
      linux: true,
      spawn:
          (
            program,
            arguments, {
            required workingDirectory,
            required environment,
          }) => spawnRun(
            arguments.first,
            arguments.sublist(1),
            workingDirectory: workingDirectory,
            environment: environment,
          ),
    );
    expect((await command.said as OutsideEnded).code, 139);
  });

  test('a command that is not there and one that does not read', () async {
    final missing = await start('no-such-command-604').said as OutsideEnded;
    expect(missing.code, 127);
    expect(missing.trouble, contains('no-such-command-604'));
    final broken = await start('if true').said as OutsideEnded;
    expect(broken.code, isNot(0));
    expect(broken.trouble, isNotNull);
  });

  test(
    'it runs in the folder, with nothing to read, and quotes whole',
    () async {
      final said = await start('''cat; pwd; echo "it's  one"''').said;
      said as OutsideEnded;
      expect(said.output, '${folder.resolveSymbolicLinksSync()}\nit\'s  one\n');
    },
  );

  test('what is hidden in the reason is shown, and it is cut', () async {
    final said = await start(r"printf 'a\033[31mb%0300d' 1 >&2; exit 1").said;
    final trouble = (said as OutsideEnded).trouble!;
    expect(trouble, startsWith('a␛[31mb'));
    expect(trouble.runes.length, OutsideCommand.maximumTrouble + 1);
  });

  test('none of several commands outlives the time to answer', () async {
    final sleep = mark();
    final command = start(
      'sleep $sleep | cat; sleep $sleep',
      patience: const Duration(milliseconds: 500),
    );
    expect(await command.said, isA<OutsideLate>());
    await command.gone;
    expect(await lives('sleep $sleep'), isFalse);
  });

  test('one deaf to the asking is ended', () async {
    final sleep = mark();
    final command = start(
      'trap "" TERM; sleep $sleep; sleep $sleep',
      patience: const Duration(milliseconds: 500),
    );
    expect(await command.said, isA<OutsideLate>());
    await command.gone;
    expect(await lives('sleep $sleep'), isFalse);
  });

  test('what it leaves behind goes with it, and holds nothing up', () async {
    final sleep = mark();
    final watch = Stopwatch()..start();
    final command = start('sleep $sleep & echo done');
    expect((await command.said as OutsideEnded).output, 'done\n');
    await command.gone;
    expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
    expect(await lives('sleep $sleep'), isFalse);
  });

  test('an answer without end is stopped', () async {
    final command = start('yes 604604604');
    expect(await command.said, isA<OutsideTooLong>());
    await command.gone;
    expect(await lives('yes 604604604'), isFalse);
  });

  test('stopped at once, it leaves nothing', () async {
    final sleep = mark();
    for (var after = 0; after < 12; after += 2) {
      final command = start('trap "" TERM; sleep $sleep; sleep $sleep');
      await Future<void>.delayed(Duration(milliseconds: after));
      // As at the end of the application: nothing is waited for but this.
      await command.stop(within: const Duration(milliseconds: 300));
      expect(await lives('sleep $sleep'), isFalse, reason: '$after ms');
      await command.gone;
    }
  });

  test('stopped before its environment is known, it never starts', () async {
    final around = Completer<Map<String, String>>();
    final command = OutsideCommand.start(
      'touch started',
      environment: around.future,
      folder: folder.path,
    );
    await command.stop(within: const Duration(milliseconds: 50));
    around.complete({'PATH': '/usr/bin:/bin'});
    await command.gone;
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(File('${folder.path}/started').existsSync(), isFalse);
  });

  test('a shell that does not start is told', () async {
    final command = OutsideCommand.start(
      'true',
      environment: const {},
      folder: '${folder.path}/none',
    );
    expect(await command.said, isA<OutsideNotStarted>());
    await command.gone;
  });
}
