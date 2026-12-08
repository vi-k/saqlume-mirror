import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/shell_place.dart';
import 'package:xterm2/xterm.dart';

/// The bottom terminal's shells under their stubs, as real processes on a
/// real terminal.
///
/// The marks and the reports are what the shells print around a command,
/// and whether a shell's hooks see the line its history would keep only the
/// shell can say. `script` gives each one a pty, as the app's does: zsh's
/// line editor and bash's prompt run only on a terminal. xterm2 is on its
/// other end and answers what the shell asks, as in the app: fish draws no
/// prompt until the terminal has answered its questions.
void main() {
  late Directory temporary;
  late String home;
  late String root;
  late String folder;

  setUp(() {
    temporary = Directory.systemTemp.createTempSync('shell_hooks_test');
    home = "${temporary.path}/it's home";
    root = '$home/Library/Application Support/Saqlume';
    folder = '$home/project';
    Directory(folder).createSync(recursive: true);
    // The owner's own prompt and history rules, as his files would set them.
    File('$home/.zshrc').writeAsStringSync(
      "PS1='owner> '\n"
      "RPROMPT='RIGHT'\n"
      'setopt hist_ignore_space\n',
    );
    File('$home/.bash_profile').writeAsStringSync(
      "PS1='owner> '\n"
      'HISTCONTROL=ignorespace\n',
    );
    File('$home/.config/fish/config.fish')
      ..createSync(recursive: true)
      ..writeAsStringSync(
        'function fish_prompt\n'
        "    printf 'owner> '\n"
        'end\n',
      );
  });

  tearDown(() => temporary.deleteSync(recursive: true));

  final fish = _onPath('fish');

  for (final (kind, shell) in [
    (ShellKind.zsh, '/bin/zsh'),
    (ShellKind.bash, '/bin/bash'),
    (ShellKind.fish, fish ?? 'fish'),
  ]) {
    final skip = kind == ShellKind.fish && fish == null
        ? 'fish is not on PATH'
        : null;

    Future<_Shell> start({String job = '1234abcd'}) async {
      final place = prepareShellPlace(root: root, folder: folder, kind: kind);
      final spawn = shellSpawn(
        shell: shell,
        place: place,
        own: jobShellHistory(root, job),
        token: _token,
        home: home,
        base: shellEnvironment(
          home: home,
          user: Platform.environment['USER'] ?? 'owner',
          shell: shell,
          path: '/usr/bin:/bin:/usr/sbin:/sbin',
          language: 'en_US.UTF-8',
          temporary: '${temporary.path}/',
        ),
        columns: 80,
        rows: 24,
      );
      final process = await Process.start(
        '/usr/bin/script',
        ['-q', '/dev/null', spawn.executable, ...spawn.arguments],
        workingDirectory: spawn.workingDirectory,
        environment: {
          ...spawn.environment,
          'BASH_SILENCE_DEPRECATION_WARNING': '1',
        },
        includeParentEnvironment: false,
      );
      final started = _Shell(process);
      addTearDown(started.close);
      await started.prompted(1);
      return started;
    }

    String ownFile() => switch (kind) {
      ShellKind.zsh => '$root/jobs/1234abcd/.zsh_history',
      ShellKind.bash => '$root/jobs/1234abcd/.bash_history',
      _ => '$home/.local/share/fish/saqlume_job_1234abcd_history',
    };

    group(kind.name, skip: skip, () {
      test("a command lands in the job's own file", () async {
        final shell = await start();
        await shell.run('echo saqlume-one');
        await shell.exit();
        expect(File(ownFile()).readAsStringSync(), contains('saqlume-one'));
      });

      test(
        'two shells of one job lose nothing when one exits',
        skip: kind == ShellKind.fish ? 'fish keeps its own merge' : null,
        () async {
          final first = await start();
          final second = await start();
          await first.run('echo saqlume-a1');
          await second.run('echo saqlume-b1');
          await first.exit();
          await second.run('echo saqlume-b2');
          await second.exit();
          final kept = File(ownFile()).readAsStringSync();
          expect(kept, contains('saqlume-a1'));
          expect(kept, contains('saqlume-b1'));
          expect(kept, contains('saqlume-b2'));
        },
      );

      test('a saved command is reported once with the token', () async {
        final shell = await start();
        await shell.run('echo saqlume-one');
        // An empty line: a new prompt, and nothing new in the history.
        await shell.run('');
        final reports = shell.reports;
        await shell.exit();
        expect(reports, ['echo saqlume-one']);
      });

      test('a command is reported with the folder it was given in, '
          'not the one it went to', () async {
        final shell = await start();
        await shell.run('cd ..');
        await shell.run('echo saqlume-up');
        final reports = shell.reports;
        final reportedIn = shell.reportedIn;
        final promptsIn = shell.promptsIn;
        await shell.exit();
        expect(reports, ['cd ..', 'echo saqlume-up']);
        expect(reportedIn, [
          Directory(folder).resolveSymbolicLinksSync(),
          Directory(home).resolveSymbolicLinksSync(),
        ]);
        // Every prompt says where it stands: the first in the project, the
        // ones after `cd ..` above it.
        expect(promptsIn.first, Directory(folder).resolveSymbolicLinksSync());
        expect(promptsIn.last, Directory(home).resolveSymbolicLinksSync());
      });

      test('a command with a leading space is not reported', () async {
        final shell = await start();
        await shell.run(' echo saqlume-secret');
        await shell.run('echo saqlume-open');
        final reports = shell.reports;
        await shell.exit();
        expect(reports, ['echo saqlume-open']);
        expect(
          File(ownFile()).readAsStringSync(),
          isNot(contains('saqlume-secret')),
        );
      });

      test('the prompt is marked A, B and the command C, D', () async {
        final shell = await start();
        await shell.run('true');
        await shell.run('false');
        await shell.exit();
        expect(shell.marks.take(10), [
          'A',
          'B',
          'C',
          'D;0',
          'A',
          'B',
          'C',
          'D;1',
          'A',
          'B',
        ]);
      });

      test('a child does not see the token', () async {
        final shell = await start();
        await shell.run('env');
        await shell.exit();
        expect(shell.output, contains('HOME='));
        expect(shell.output, isNot(contains('SAQLUME_')));
      });

      test(
        'the line is reported as it is typed, without the right prompt',
        skip: kind == ShellKind.zsh ? null : 'only zsh reports its line',
        () async {
          final shell = await start();
          await shell.type('git st');
          await shell.reportsLine('git st');
          await shell.type('\x7f\x7f');
          await shell.reportsLine('git ');
          await shell.type('\x15');
          await shell.exit();
        },
      );

      test(
        'the line is reported when it is asked, without the suggestion',
        skip: kind == ShellKind.fish ? null : 'only fish is asked for its line',
        () async {
          final shell = await start();
          await shell.type(askLineKey);
          await shell.reportsLine('');
          await shell.run('echo saqlume-one');
          // The suggestion of the command just run stands after it.
          await shell.type('ech');
          await Future<void>.delayed(const Duration(milliseconds: 200));
          await shell.type(askLineKey);
          await shell.reportsLine('ech');
          await shell.type(' a;b$askLineKey');
          await shell.reportsLine('ech a;b');
          await shell.type('\x15');
          await shell.exit();
        },
      );

      test("the owner's prompt survives", () async {
        final shell = await start();
        await shell.exit();
        expect(shell.output, contains('\x1b]133;A\x07owner> \x1b]133;B\x07'));
      });
    });
  }
}

const _token = '00112233445566778899aabbccddeeff';

final _osc = RegExp('\x1b\\]([^\x07\x1b]*)(?:\x07|\x1b\\\\)');

/// An OSC ended by BEL, as the stubs end theirs.
final _belOsc = RegExp('\x1b\\]([^\x07\x1b]*)\x07');

final class _Shell {
  _Shell(this._process) {
    unawaited(_process.exitCode.then((_) => _exited = true));
    unawaited(_process.stderr.drain<void>());
    _terminal.onOutput = _process.stdin.write;
    _process.stdout.transform(const Utf8Decoder(allowMalformed: true)).listen((
      text,
    ) {
      _said.write(text);
      _terminal.write(text);
    });
  }

  final Process _process;
  var _exited = false;
  final _said = StringBuffer();
  final _terminal = Terminal(maxLines: 1000);

  String get output => _said.toString();

  Iterable<String> get _oscs =>
      _osc.allMatches(output).map((match) => match[1]!);

  /// The stub's OSC 133 marks, without their number: fish 4 sets marks of
  /// its own beside them, ended by ST.
  List<String> get marks => [
    for (final match in _belOsc.allMatches(output))
      if (match[1]!.startsWith('133;')) match[1]!.substring(4),
  ];

  /// The commands reported with the right token, decoded.
  List<String> get reports => [
    for (final fields in _reported) utf8.decode(base64.decode(fields[0])),
  ];

  /// The folders the reported commands were given in, decoded; a report
  /// without one, as bash sends it with no DEBUG trap, gives null.
  List<String?> get reportedIn => [
    for (final fields in _reported)
      fields.length > 1 ? utf8.decode(base64.decode(fields[1])) : null,
  ];

  /// The folders the prompts stood in, as the stub said them with the
  /// right token, decoded.
  List<String> get promptsIn => [
    for (final osc in _oscs)
      if (osc.startsWith('$folderOsc;$_token;'))
        utf8.decode(base64.decode(osc.substring('$folderOsc;$_token;'.length))),
  ];

  /// The fields after the token of each report with the right token.
  Iterable<List<String>> get _reported => [
    for (final osc in _oscs)
      if (osc.startsWith('7700;$_token;'))
        osc.substring('7700;$_token;'.length).split(';'),
  ];

  /// The lines at the prompt reported with the right token, in order.
  List<String> get lines => [
    for (final osc in _oscs)
      if (osc.startsWith('$inputOsc;$_token;'))
        osc.substring('$inputOsc;$_token;'.length),
  ];

  int get _prompts => marks.where((mark) => mark == 'B').length;

  /// Types [text], and no Return.
  Future<void> type(String text) async => _process.stdin.write(text);

  /// Waits for [line] to be the last line reported.
  Future<void> reportsLine(String line) async {
    for (var tick = 0; tick < 200; tick++) {
      if (lines.isNotEmpty && lines.last == line) return;
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    fail('no line ${jsonEncode(line)} in: ${jsonEncode(lines)}');
  }

  Future<void> prompted(int count) async {
    for (var tick = 0; tick < 200; tick++) {
      if (_prompts >= count) return;
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    fail('no prompt #$count in: ${jsonEncode(output)}');
  }

  /// Types [command] and waits for the prompt after it.
  Future<void> run(String command) async {
    final before = _prompts;
    _process.stdin.write('$command\r');
    await prompted(before + 1);
  }

  /// A shell a case left, as one that failed leaves it: `script` killed
  /// takes its pty, and the shell hears the hang-up. Left to the end of the
  /// run, `script` hands the shell an end of file at most, and a shell with
  /// a line typed lives on: pairs of them from 20 and 22 October were found.
  Future<void> close() async {
    if (_exited) return;
    _process.kill(ProcessSignal.sigkill);
    await _process.exitCode.timeout(const Duration(seconds: 5));
  }

  Future<void> exit() async {
    _process.stdin.write('exit\r');
    await _process.exitCode.timeout(const Duration(seconds: 5));
    // The last bytes of the pty may come after the exit.
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

String? _onPath(String name) {
  for (final directory in (Platform.environment['PATH'] ?? '').split(':')) {
    if (directory.isEmpty) continue;
    if (File('$directory/$name').existsSync()) return '$directory/$name';
  }
  return null;
}
