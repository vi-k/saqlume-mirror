import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/shell_place.dart';

/// The bottom terminal's zsh under its place, as a real process.
///
/// The stubs are text a case can read, but whether zsh reads them in the
/// order the spec counts on — the owner's files first, the history after
/// them — only zsh can say. No pty here: an interactive zsh on a pipe reads
/// its startup files and keeps its history the same way.
void main() {
  late Directory temporary;
  late String home;
  late String root;
  late String folder;

  setUp(() {
    temporary = Directory.systemTemp.createTempSync('bottom_shell_test');
    // A space and a quote, as the real place always has the one and a home
    // may have the other.
    home = "${temporary.path}/it's home";
    root = '$home/Library/Application Support/Saqlume';
    folder = '$home/project';
    Directory(folder).createSync(recursive: true);
    // As an owner's .zshrc often does: the history file named by itself.
    File('$home/.zshrc').writeAsStringSync(
      'print -r -- read > ${_word('$home/zshrc-was-read')}\n'
      r'HISTFILE=$HOME/.zsh_history'
      '\n',
    );
  });

  tearDown(() => temporary.deleteSync(recursive: true));

  Future<Process> zsh() async {
    final place = prepareShellPlace(
      root: root,
      folder: folder,
      kind: ShellKind.zsh,
    );
    final spawn = shellSpawn(
      shell: '/bin/zsh',
      place: place,
      own: jobShellHistory(root, '1234abcd'),
      token: '00112233445566778899aabbccddeeff',
      home: home,
      base: shellEnvironment(
        home: home,
        user: Platform.environment['USER'] ?? 'owner',
        shell: '/bin/zsh',
        path: '/usr/bin:/bin',
        language: 'en_US.UTF-8',
        temporary: '${temporary.path}/',
      ),
      columns: 80,
      rows: 24,
    );
    return Process.start(
      spawn.executable,
      [...spawn.arguments, '-i'],
      workingDirectory: spawn.workingDirectory,
      environment: spawn.environment,
      includeParentEnvironment: false,
    );
  }

  String history() => '$root/jobs/1234abcd/.zsh_history';

  Future<bool> soon(bool Function() test) async {
    for (var tick = 0; tick < 40; tick++) {
      if (test()) return true;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    return test();
  }

  test("zsh reads the home's .zshrc under the place", () async {
    final shell = await zsh();
    unawaited(shell.stderr.drain<void>());
    final said = shell.stdout.transform(utf8.decoder).join();
    shell.stdin.writeln('exit');
    expect(await shell.exitCode.timeout(const Duration(seconds: 5)), 0);
    await said;
    expect(File('$home/zshrc-was-read').readAsStringSync(), 'read\n');
  });

  test('a command is in the history file before the shell ends', () async {
    final shell = await zsh();
    unawaited(shell.stderr.drain<void>());
    unawaited(shell.stdout.drain<void>());
    shell.stdin.writeln('echo saqlume-one');
    final written = await soon(
      () =>
          File(history()).existsSync() &&
          File(history()).readAsStringSync().contains('echo saqlume-one'),
    );
    shell.stdin.writeln('exit');
    await shell.exitCode.timeout(const Duration(seconds: 5));
    expect(written, isTrue);
  });

  test("a new shell sees the last one's commands", () async {
    final first = await zsh();
    unawaited(first.stderr.drain<void>());
    unawaited(first.stdout.drain<void>());
    first.stdin
      ..writeln('echo saqlume-one')
      ..writeln('exit');
    await first.exitCode.timeout(const Duration(seconds: 5));

    final second = await zsh();
    unawaited(second.stderr.drain<void>());
    final said = second.stdout.transform(utf8.decoder).join();
    second.stdin
      ..writeln('fc -ln 1')
      ..writeln('exit');
    await second.exitCode.timeout(const Duration(seconds: 5));
    expect(await said, contains('echo saqlume-one'));
  });

  test('exit ends the shell', () async {
    final shell = await zsh();
    unawaited(shell.stderr.drain<void>());
    unawaited(shell.stdout.drain<void>());
    shell.stdin.writeln('exit');
    expect(await shell.exitCode.timeout(const Duration(seconds: 2)), 0);
  });
}

/// [text] as one word of zsh.
String _word(String text) => "'${text.replaceAll("'", r"'\''")}'";
