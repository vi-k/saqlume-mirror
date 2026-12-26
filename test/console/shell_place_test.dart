import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/codex_draft.dart';
import 'package:saqlume/console/console_launch.dart';
import 'package:saqlume/console/shell_place.dart';
import 'package:saqlume/shared/fnv.dart';

void main() {
  late Directory temporary;
  late String root;

  setUp(() {
    temporary = Directory.systemTemp.createTempSync('shell_place_test');
    root = '${temporary.path}/Application Support/Saqlume';
  });

  tearDown(() => temporary.deleteSync(recursive: true));

  String read(String path) => File(path).readAsStringSync();

  String lastLine(String text) =>
      text.split('\n').where((line) => line.trim().isNotEmpty).last;

  Map<String, String> base({String? runBin}) => shellEnvironment(
    home: '/Users/owner',
    user: 'owner',
    shell: '/bin/zsh',
    path: '/usr/bin:/bin',
    language: 'ru_RU.UTF-8',
    temporary: '/var/folders/xy/T/',
    runBin: runBin,
  );

  test("the key is sixteen hex digits of the folder's FNV-1a", () {
    final key = shellFolderKey('/Users/owner/dev/saqlume');
    expect(key, fnv1a64('/Users/owner/dev/saqlume'));
    expect(key, hasLength(16));
  });

  test('the kind of a shell is told by its name', () {
    expect(shellKindOf('/bin/zsh'), ShellKind.zsh);
    expect(shellKindOf('/opt/homebrew/bin/bash'), ShellKind.bash);
    expect(shellKindOf('/opt/homebrew/bin/fish'), ShellKind.fish);
    expect(shellKindOf('/bin/tcsh'), ShellKind.other);
  });

  test("a place holds the folder's path for the eye", () {
    final place = prepareShellPlace(
      root: root,
      folder: '/Users/owner/dev/saqlume',
      kind: ShellKind.zsh,
    );
    expect(
      place.directory,
      '$root/shells/${shellFolderKey('/Users/owner/dev/saqlume')}',
    );
    expect(read('${place.directory}/path'), '/Users/owner/dev/saqlume\n');
  });

  test("zsh gets three stubs that read the owner's files", () {
    final place = prepareShellPlace(
      root: root,
      folder: '/Users/owner/dev/saqlume',
      kind: ShellKind.zsh,
    );
    expect(
      read('${place.directory}/.zshenv'),
      contains('source $_home/.zshenv'),
    );
    expect(
      read('${place.directory}/.zprofile'),
      contains(r'source $_saqlume_dot/.zprofile'),
    );
    final zshrc = read('${place.directory}/.zshrc');
    expect(zshrc, contains(r'source $ZDOTDIR/.zshrc'));
    expect(zshrc, contains('setopt inc_append_history'));
    expect(zshrc, contains('unsetopt share_history'));
    expect(lastLine(zshrc), r'HISTFILE=$_saqlume_histfile');
  });

  test("a space or a quote in the place does not end the stub's string", () {
    root = "${temporary.path}/it's Application Support";
    final place = prepareShellPlace(
      root: root,
      folder: '/Users/owner/dev/saqlume',
      kind: ShellKind.zsh,
    );
    final quoted = place.directory.replaceAll("'", r"'\''");
    expect(read('${place.directory}/.zshenv'), contains("!= '$quoted' ]]"));
  });

  test('bash gets its rc file and fish its script, and no zsh stubs', () {
    final bash = prepareShellPlace(
      root: root,
      folder: '/Users/owner/dev/saqlume',
      kind: ShellKind.bash,
    );
    expect(File('${bash.directory}/.zshrc').existsSync(), isFalse);
    expect(read('${bash.directory}/bashrc'), contains('shopt -s histappend'));
    expect(File('${bash.directory}/path').existsSync(), isTrue);
    final fish = prepareShellPlace(
      root: root,
      folder: '/Users/owner/dev/other',
      kind: ShellKind.fish,
    );
    expect(read('${fish.directory}/saqlume.fish'), contains('fish_preexec'));
  });

  /// GNU base64, Linux's, breaks its line every 76 characters, and fish
  /// splits a substitution by lines into arguments: printf then repeats its
  /// format, and a command longer than 57 bytes came into the history cut
  /// short (review of task 111, finding 11). zsh and bash quote theirs, and
  /// the terminal drops a line break inside an OSC.
  test("fish's stub hands every base64 on one line", () {
    final fish = prepareShellPlace(
      root: root,
      folder: '/Users/owner/dev/other',
      kind: ShellKind.fish,
    );
    final stub = read('${fish.directory}/saqlume.fish');
    final calls = RegExp(r'/usr/bin/base64[^)]*\)').allMatches(stub).toList();
    expect(calls, isNotEmpty);
    for (final call in calls) {
      expect(call[0], "/usr/bin/base64 | string join '')");
    }
  });

  ConsoleSpawnFor spawnOf(
    ShellKind kind, {
    String shell = '/bin/zsh',
    String? runBin,
  }) {
    final folder = Directory('${temporary.path}/project')
      ..createSync(recursive: true);
    final place = prepareShellPlace(
      root: root,
      folder: folder.path,
      kind: kind,
    );
    return (
      place: place,
      spawn: shellSpawn(
        shell: shell,
        place: place,
        own: jobShellHistory(root, _job),
        token: _token,
        home: '/Users/owner',
        base: base(runBin: runBin),
        columns: 100,
        rows: 20,
      ),
    );
  }

  test('zsh is told its place by ZDOTDIR', () {
    final (:place, :spawn) = spawnOf(ShellKind.zsh);
    expect(spawn.executable, '/bin/zsh');
    expect(spawn.arguments, ['-l']);
    expect(spawn.workingDirectory, place.folder);
    expect(spawn.environment['ZDOTDIR'], place.directory);
    expect((spawn.columns, spawn.rows), (100, 20));
  });

  test('bash runs with its rc file, not as a login shell', () {
    final (:place, :spawn) = spawnOf(ShellKind.bash, shell: '/bin/bash');
    expect(spawn.arguments, ['--rcfile', '${place.directory}/bashrc', '-i']);
    final bashrc = read('${place.directory}/bashrc');
    expect(bashrc, contains('. /etc/profile'));
    expect(
      bashrc.indexOf('~/.bash_profile'),
      lessThan(bashrc.indexOf('~/.bash_login')),
    );
    expect(
      bashrc.indexOf('~/.bash_login'),
      lessThan(bashrc.indexOf('~/.profile')),
    );
  });

  test('fish sources its script after its own config', () {
    final (:place, :spawn) = spawnOf(
      ShellKind.fish,
      shell: '/opt/homebrew/bin/fish',
    );
    expect(spawn.arguments, [
      '-l',
      '-C',
      "source '${place.directory}/saqlume.fish'",
    ]);
  });

  test("every shell gets the token and its job's history file", () {
    final zsh = spawnOf(ShellKind.zsh).spawn.environment;
    expect(zsh['SAQLUME_TOKEN'], _token);
    expect(zsh['SAQLUME_HISTFILE'], '$root/jobs/$_job/.zsh_history');
    expect(Directory('$root/jobs/$_job').existsSync(), isTrue);
    final bash = spawnOf(ShellKind.bash, shell: '/bin/bash').spawn.environment;
    expect(bash['SAQLUME_TOKEN'], _token);
    expect(bash['SAQLUME_HISTFILE'], '$root/jobs/$_job/.bash_history');
    final fish = spawnOf(
      ShellKind.fish,
      shell: '/opt/homebrew/bin/fish',
    ).spawn.environment;
    expect(fish['SAQLUME_TOKEN'], _token);
    expect(fish['fish_history'], 'saqlume_job_$_job');
  });

  test('another shell gets neither', () {
    final (place: _, :spawn) = spawnOf(ShellKind.other, shell: '/bin/tcsh');
    expect(spawn.arguments, ['-l']);
    expect(spawn.environment.keys, unorderedEquals(base().keys));
  });

  /// As a terminal of the system gives it: the owner's choice of 2026-10-21.
  test("the ssh agent's socket comes along when launchd has one", () {
    final withAgent = shellEnvironment(
      home: '/Users/owner',
      user: 'owner',
      shell: '/bin/zsh',
      path: '/usr/bin:/bin',
      language: 'ru_RU.UTF-8',
      temporary: '/var/folders/xy/T/',
      sshAgent: '/var/run/x/Listeners',
    );
    expect(withAgent.keys, [..._nine, 'SSH_AUTH_SOCK']);
    expect(withAgent['SSH_AUTH_SOCK'], '/var/run/x/Listeners');
  });

  /// Decision of task 149, §3: a command typed in a terminal of the window
  /// finds the helper's `saqlume-run` by the variable.
  test("the helper's saqlume-run comes along when it is there", () {
    final withRun = shellEnvironment(
      home: '/Users/owner',
      user: 'owner',
      shell: '/bin/zsh',
      path: '/usr/bin:/bin',
      language: 'ru_RU.UTF-8',
      temporary: '/var/folders/xy/T/',
      runBin:
          '/Users/owner/Library/Application Support/Saqlume/bin/saqlume-run',
    );
    expect(withRun.keys, [..._nine, 'SAQLUME_RUN_BIN']);
    expect(
      withRun['SAQLUME_RUN_BIN'],
      '/Users/owner/Library/Application Support/Saqlume/bin/saqlume-run',
    );
    expect(base().containsKey('SAQLUME_RUN_BIN'), isFalse);
  });

  test("the shell's environment is the nine variables and its history's", () {
    expect(base().keys, unorderedEquals(_nine));
    expect(base()['LOGNAME'], 'owner');
    expect(base()['SHELL'], '/bin/zsh');
    expect(base()['TMPDIR'], '/var/folders/xy/T/');
    final (place: _, :spawn) = spawnOf(ShellKind.zsh);
    expect(
      spawn.environment.keys,
      unorderedEquals([
        ..._nine,
        'ZDOTDIR',
        'SAQLUME_HISTFILE',
        'SAQLUME_TOKEN',
        'SAQLUME_DRAFTS',
        'SAQLUME_EDITOR',
      ]),
    );
  });

  test('a folder gone from the disk starts the shell at home', () {
    final place = prepareShellPlace(
      root: root,
      folder: '${temporary.path}/gone',
      kind: ShellKind.zsh,
    );
    final spawn = shellSpawn(
      shell: '/bin/zsh',
      place: place,
      own: jobShellHistory(root, _job),
      token: _token,
      home: '/Users/owner',
      base: base(),
      columns: 80,
      rows: 24,
    );
    expect(spawn.workingDirectory, '/Users/owner');
  });

  test("a job's histories go with the job", () {
    final fish = Directory('${temporary.path}/fish')..createSync();
    for (final job in ['0000aaaa', '0000bbbb']) {
      Directory('$root/jobs/$job').createSync(recursive: true);
      File('$root/jobs/$job/.zsh_history').writeAsStringSync('ls\n');
      File('${fish.path}/saqlume_job_${job}_history').writeAsStringSync('');
    }
    File('${fish.path}/saqlume_0123456789abcdef_history').writeAsStringSync('');

    sweepJobHistories(
      root,
      jobExists: (job) => job == '0000aaaa',
      fishData: fish.path,
    );

    expect(Directory('$root/jobs/0000aaaa').existsSync(), isTrue);
    expect(Directory('$root/jobs/0000bbbb').existsSync(), isFalse);
    expect(
      File('${fish.path}/saqlume_job_0000aaaa_history').existsSync(),
      isTrue,
    );
    expect(
      File('${fish.path}/saqlume_job_0000bbbb_history').existsSync(),
      isFalse,
    );
    expect(
      File('${fish.path}/saqlume_0123456789abcdef_history').existsSync(),
      isTrue,
    );
  });

  test("a terminal's history is its own, under terminals/", () {
    final own = terminalShellHistory(root, 't0123abcd');
    expect(own.directory, '$root/terminals/t0123abcd');
    expect(own.fish, 'saqlume_terminal_t0123abcd');
    expect(jobShellHistory(root, _job).directory, '$root/jobs/$_job');
  });

  test('a terminal is named t and eight hexadecimal digits, nothing else', () {
    expect(isTerminalId('t0123abcd'), isTrue);
    for (final bad in [
      null,
      '',
      't0123abc',
      't0123abcde',
      'T0123abcd',
      'tg123abcd',
      '0123abcd',
      '../t0123ab',
    ]) {
      expect(isTerminalId(bad), isFalse, reason: '$bad');
    }
  });

  test('the histories of terminals the window no longer keeps go', () {
    final fish = Directory('${temporary.path}/fish')..createSync();
    for (final id in ['t0000aaaa', 't0000bbbb']) {
      Directory('$root/terminals/$id').createSync(recursive: true);
      File('$root/terminals/$id/.zsh_history').writeAsStringSync('ls\n');
      File('${fish.path}/saqlume_terminal_${id}_history').writeAsStringSync('');
    }
    File('${fish.path}/saqlume_job_${_job}_history').writeAsStringSync('');
    Directory('$root/jobs/$_job').createSync(recursive: true);

    sweepTerminalHistories(root, kept: {'t0000aaaa'}, fishData: fish.path);

    expect(Directory('$root/terminals/t0000aaaa').existsSync(), isTrue);
    expect(Directory('$root/terminals/t0000bbbb').existsSync(), isFalse);
    expect(
      File('${fish.path}/saqlume_terminal_t0000aaaa_history').existsSync(),
      isTrue,
    );
    expect(
      File('${fish.path}/saqlume_terminal_t0000bbbb_history').existsSync(),
      isFalse,
    );
    expect(
      File('${fish.path}/saqlume_job_${_job}_history').existsSync(),
      isTrue,
    );
    expect(Directory('$root/jobs/$_job').existsSync(), isTrue);
  });

  test("a sweep keeps the bottom terminal's history of a terminal kept", () {
    final fish = Directory('${temporary.path}/fish')..createSync();
    for (final id in ['t0000aaaa', 't0000bbbb']) {
      Directory(terminalBottomHistory(root, id).directory)
          .createSync(recursive: true);
      File('${fish.path}/${terminalBottomHistory(root, id).fish}_history')
          .writeAsStringSync('');
    }

    sweepTerminalHistories(root, kept: {'t0000aaaa'}, fishData: fish.path);

    expect(Directory('$root/terminals/t0000aaaa/bottom').existsSync(), isTrue);
    expect(
      File('${fish.path}/saqlume_terminal_t0000aaaa_bottom_history')
          .existsSync(),
      isTrue,
    );
    expect(Directory('$root/terminals/t0000bbbb').existsSync(), isFalse);
    expect(
      File('${fish.path}/saqlume_terminal_t0000bbbb_bottom_history')
          .existsSync(),
      isFalse,
    );
  });

  test('a sweep of terminals with none yet does nothing', () {
    sweepTerminalHistories(
      root,
      kept: const {},
      fishData: '${temporary.path}/none',
    );
    expect(Directory('$root/terminals').existsSync(), isFalse);
  });

  test("a terminal's shell gets its own history file", () {
    final place = prepareShellPlace(
      root: root,
      folder: temporary.path,
      kind: ShellKind.zsh,
    );
    final spawn = shellSpawn(
      shell: '/bin/zsh',
      place: place,
      own: terminalShellHistory(root, 't0123abcd'),
      token: _token,
      home: '/Users/owner',
      base: base(),
      columns: 80,
      rows: 24,
    );
    expect(
      spawn.environment['SAQLUME_HISTFILE'],
      '$root/terminals/t0123abcd/.zsh_history',
    );
    expect(Directory('$root/terminals/t0123abcd').existsSync(), isTrue);
  });

  test('the sweep takes places whose folder is gone and keeps the rest', () {
    final kept = Directory('${temporary.path}/kept')..createSync();
    final gone = Directory('${temporary.path}/gone')..createSync();
    final keptPlace = prepareShellPlace(
      root: root,
      folder: kept.path,
      kind: ShellKind.zsh,
    );
    final gonePlace = prepareShellPlace(
      root: root,
      folder: gone.path,
      kind: ShellKind.zsh,
    );
    final nameless = Directory('$root/shells/0000000000000000')
      ..createSync(recursive: true);
    gone.deleteSync();

    sweepShellPlaces(root);

    expect(Directory(keptPlace.directory).existsSync(), isTrue);
    expect(Directory(gonePlace.directory).existsSync(), isFalse);
    expect(nameless.existsSync(), isFalse);
  });

  test('the sweep keeps a place on a volume that is not mounted', () {
    final unmounted = prepareShellPlace(
      root: root,
      folder: '/Volumes/saqlume-volume-not-mounted-$pid/project',
      kind: ShellKind.zsh,
    );
    final mounted = Directory('/Volumes').listSync().first.path;
    final goneThere = prepareShellPlace(
      root: root,
      folder: '$mounted/saqlume-folder-gone-$pid',
      kind: ShellKind.zsh,
    );

    sweepShellPlaces(root);

    expect(Directory(unmounted.directory).existsSync(), isTrue);
    expect(Directory(goneThere.directory).existsSync(), isFalse);
  }, tags: 'macos');

  test('a sweep with no places yet does nothing', () {
    expect(() => sweepShellPlaces(root), returnsNormally);
  });

  /// `codex_draft.dart`: every stub wraps `codex` so that codex's `$VISUAL`
  /// is Saqlume's editor and the owner's own is what it hands on to.
  group("codex's editor", () {
    late String owner;
    late String bin;

    setUp(() {
      owner = Directory('${temporary.path}/owner').path;
      Directory(owner).createSync(recursive: true);
      bin = '${temporary.path}/bin';
      Directory(bin).createSync();
      // A codex that says what it was given.
      File('$bin/codex').writeAsStringSync(
        '#!/bin/sh\n'
        'printf "args=%s\\n" "\$*"\n'
        'printf "VISUAL=%s\\n" "\$VISUAL"\n'
        'printf "SAQLUME_VISUAL=%s\\n" "\${SAQLUME_VISUAL-unset}"\n'
        'printf "SAQLUME_DRAFTS=%s\\n" "\$SAQLUME_DRAFTS"\n'
        'printf "SAQLUME_RUN_BIN=%s\\n" "\${SAQLUME_RUN_BIN-unset}"\n',
      );
      Process.runSync('/bin/chmod', ['+x', '$bin/codex']);
    });

    /// What [line] prints in [kind]'s shell, started as the bottom terminal
    /// starts it, with [owner] for its home and [runBin] in its base.
    Future<String> shellSays(
      ShellKind kind,
      String shell,
      String line, {
      String? visual,
      String? runBin,
    }) async {
      final (:place, :spawn) = spawnOf(kind, shell: shell, runBin: runBin);
      final environment = {
        ...spawn.environment,
        'HOME': owner,
        'PATH': '/usr/bin:/bin',
        'FAKE': bin,
        'VISUAL': ?visual,
      };
      // The fake first once the startup files are read: `/etc/profile`'s
      // `path_helper` puts the system's folders before it, and with them a
      // codex installed there.
      final arguments = switch (kind) {
        ShellKind.zsh => ['-i', '-c', 'PATH=\$FAKE:\$PATH; $line'],
        ShellKind.bash => [
          ...spawn.arguments,
          '-c',
          'PATH=\$FAKE:\$PATH; $line',
        ],
        ShellKind.fish => [
          ...spawn.arguments,
          '-c',
          'set PATH \$FAKE \$PATH; $line',
        ],
        ShellKind.other => throw ArgumentError(kind),
      };
      final result = await Process.run(
        shell,
        arguments,
        environment: environment,
        includeParentEnvironment: false,
        workingDirectory: place.folder,
      );
      return '${result.stdout}';
    }

    /// Codex review of task 522, round 1, finding 2: `for i in 1`, Return,
    /// a character typed and taken back was reported as no line at all.
    test(
      'zsh: a continuation line is reported with the lines before it',
      () async {
        Future<String> reported(String before, String line) => shellSays(
          ShellKind.zsh,
          '/bin/zsh',
          "PREBUFFER=\$'$before'; BUFFER='$line'; _saqlume_report_line",
        );

        expect(
          await reported(r'for i in 1\n', ''),
          endsWith(';for i in 1\\n\x07'),
        );
        expect(
          await reported(r'for i in 1\n', 'do'),
          endsWith(';for i in 1\\ndo\x07'),
        );
        expect(await reported('', 'ls'), endsWith(';ls\x07'));
      },
      tags: 'macos',
    );

    /// `codex resume x` in [kind]'s shell: what codex was given, by name.
    Future<Map<String, String>> codexIn(
      ShellKind kind,
      String shell, {
      String? visual,
      String? runBin,
    }) async {
      final said = await shellSays(
        kind,
        shell,
        'codex resume x',
        visual: visual,
        runBin: runBin,
      );
      return {
        for (final line in said.split('\n'))
          if (line.indexOf('=') case final at when at > 0)
            line.substring(0, at): line.substring(at + 1),
      };
    }

    const own = _job;

    for (final (kind, shell) in [
      (ShellKind.zsh, '/bin/zsh'),
      (ShellKind.bash, '/bin/bash'),
      (ShellKind.fish, '/opt/homebrew/bin/fish'),
    ]) {
      test(
        '${kind.name}: codex gets the editor and the folder, and the '
        "owner's VISUAL to hand on to",
        () async {
          final given = await codexIn(kind, shell, visual: 'vim -f');

          expect(given['args'], 'resume x');
          expect(given['VISUAL'], codexVisual(root));
          expect(given['SAQLUME_VISUAL'], 'vim -f');
          expect(given['SAQLUME_DRAFTS'], jobShellHistory(root, own).directory);
          expect(
            codexDraftReachable(jobShellHistory(root, own).directory),
            isTrue,
          );
          expect(
            File(codexEditorPath(root)).readAsStringSync(),
            codexEditorScript,
          );
        },
        skip: File(shell).existsSync() ? false : 'no $shell here',
        tags: 'macos',
      );
    }

    // The real one's path has a space in it.
    const runBin = '/Users/owner/Library/Application Support/Saqlume/bin/run';

    for (final (kind, shell) in [
      (ShellKind.zsh, '/bin/zsh'),
      (ShellKind.bash, '/bin/bash'),
      (ShellKind.fish, '/opt/homebrew/bin/fish'),
    ]) {
      /// Decision of task 149, §3: the stubs take away their own variables
      /// by name, and this one is not theirs.
      test(
        "${kind.name}: a command typed there finds the helper's saqlume-run",
        () async {
          final said = await shellSays(
            kind,
            shell,
            'printenv SAQLUME_RUN_BIN',
            runBin: runBin,
          );

          expect(said.trim(), runBin);
        },
        skip: File(shell).existsSync() ? false : 'no $shell here',
        tags: 'macos',
      );

      /// Decision of task 149, р1.8: a codex started here may start codex's
      /// shared server, and the server would hand the variable to every
      /// thread, of the window or not.
      test(
        '${kind.name}: codex is started without the variable',
        () async {
          final given = await codexIn(kind, shell, runBin: runBin);

          expect(given['args'], 'resume x');
          expect(given['SAQLUME_DRAFTS'], jobShellHistory(root, own).directory);
          expect(given['SAQLUME_RUN_BIN'], 'unset');
        },
        skip: File(shell).existsSync() ? false : 'no $shell here',
        tags: 'macos',
      );
    }

    test("zsh: a codex function of the owner's own is left alone", () async {
      File('$owner/.zshrc')
          .writeAsStringSync('codex() { print -r -- "args=own \$*" }\n');

      final given = await codexIn(ShellKind.zsh, '/bin/zsh');

      expect(given, {'args': 'own resume x'});
      expect(
        codexDraftReachable(jobShellHistory(root, own).directory),
        isFalse,
      );
    }, tags: 'macos');
  });
}

typedef ConsoleSpawnFor = ({ShellPlace place, ConsoleSpawn spawn});

const _home = r'$HOME';

const _job = '1234abcd';

const _token = '00112233445566778899aabbccddeeff';

const _nine = [
  'HOME',
  'USER',
  'LOGNAME',
  'SHELL',
  'PATH',
  'TERM',
  'COLORTERM',
  'LANG',
  'TMPDIR',
];
