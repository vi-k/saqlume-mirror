import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/console/console_launch.dart';
import 'package:saqlume/console/saqlume_run_bin.dart';
import 'package:saqlume/core/native/native_control.dart';
import 'package:saqlume/core/platform/linux_host.dart';
import 'package:saqlume/core/platform/places.dart';
import 'package:saqlume/core/platform/window_memory_file.dart';

import '../support/real_shell.dart';

/// What the console starts and where it looks: the cases of `ConsoleJob`,
/// `ConsoleLaunch` and its job folder from `macos/RunnerTests/ConsoleTests.swift`,
/// one by one, and the ones the Dart side adds — a shell that hangs and a
/// `claude` that goes away.
void main() {
  late Directory room;

  setUp(() {
    room = Directory.systemTemp.createTempSync('saqlume-console-launch');
    addTearDown(() => room.deleteSync(recursive: true));
  });

  /// A shell script in the case's own folder, ready to run.
  String script(String name, String text) {
    final file = File('${room.path}/$name')..writeAsStringSync(text);
    Process.runSync('/bin/chmod', ['755', file.path]);
    return file.path;
  }

  /// The job's own file under the case's home, as Claude Code keeps it.
  void state(String job, String text) {
    File('${room.path}/.claude/jobs/$job/state.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
  }

  /// Whether a process whose command line has [pattern] is still there after
  /// a while; a killed one takes a moment to be reaped.
  Future<bool> stillRunning(String pattern) async {
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (DateTime.now().isBefore(deadline)) {
      if (Process.runSync('/usr/bin/pgrep', ['-f', pattern]).exitCode != 0) {
        return false;
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    return true;
  }

  test('only eight lowercase hexadecimal digits are a job', () {
    expect(isJobName('b7a261de'), isTrue);
    expect(isJobName('00000000'), isTrue);
    for (final word in [
      null,
      '',
      'b7a261d',
      'b7a261de0',
      'B7A261DE',
      'b7a261dg',
      '--help',
      'b7a2 1de',
      'b7a261dé',
      'b7a261de\n',
    ]) {
      expect(isJobName(word), isFalse, reason: '$word');
    }
  });

  /// A thread of codex's server reaches a shell's command line.
  test('only a lowercase UUID is a codex thread, and resumes', () {
    const thread = '01a162a6-d728-7b71-b2c7-386e6a1a62e1';
    expect(resumeThreadCommand(thread), 'codex resume $thread');
    for (final word in [
      '',
      '01A162A6-D728-7B71-B2C7-386E6A1A62E1',
      '01a162a6d7287b71b2c7386e6a1a62e1',
      '01a162a6-d728-7b71-b2c7-386e6a1a62e1; rm -rf ~',
      '--help',
      '$thread\n',
    ]) {
      expect(resumeThreadCommand(word), isNull, reason: word);
    }
  });

  /// Only the terminal's own variables: the agent or the terminal Saqlume was
  /// started from would otherwise tell Claude Code it runs inside them.
  test("the viewer gets a terminal's variables and nothing of the app's", () {
    const inherited = {
      'HOME': '/Users/o',
      'USER': 'o',
      'PATH': '/usr/bin:/bin',
      'CLAUDECODE': '1',
      'CLAUDE_CODE_ENTRYPOINT': 'cli',
      'CMUX_SURFACE_ID': 'F-1',
      'LANG': 'C',
      'TMUX': '/tmp/tmux-501/default',
    };

    final environment = consoleEnvironment(
      home: inherited['HOME']!,
      user: inherited['USER']!,
      path: inherited['PATH']!,
      language: 'ru_RU.UTF-8',
    );

    expect(
      [for (final MapEntry(:key, :value) in environment.entries) '$key=$value'],
      [
        'TERM=xterm-256color',
        'COLORTERM=truecolor',
        'LANG=ru_RU.UTF-8',
        'FORCE_HYPERLINK=1',
        'HOME=/Users/o',
        'USER=o',
        'PATH=/usr/bin:/bin',
      ],
    );
  });

  /// What launchd gives every app of the session, and a terminal of the
  /// system its shells: without it `git push` over ssh asks for the key's
  /// passphrase, and an agent in a console has no one to answer it. The
  /// owner's choice of 2026-10-21.
  test("the ssh agent's socket comes along when launchd has one", () {
    Map<String, String> withAgent(String? agent) => consoleEnvironment(
      home: '/Users/o',
      user: 'o',
      path: '/usr/bin:/bin',
      language: 'C',
      sshAgent: agent,
    );

    expect(withAgent('/var/run/x/Listeners').entries.last.key, 'SSH_AUTH_SOCK');
    expect(
      withAgent('/var/run/x/Listeners')['SSH_AUTH_SOCK'],
      '/var/run/x/Listeners',
    );
    expect(withAgent(null), isNot(contains('SSH_AUTH_SOCK')));
  });

  test("launchd says where the ssh agent is, or nothing", () async {
    final asked = <String>[];
    Future<ProcessResult> Function(String, List<String>) answering(
      int code,
      String said,
    ) => (executable, arguments) async {
      asked.add([executable, ...arguments].join(' '));
      return ProcessResult(1, code, said, '');
    };

    expect(
      await launchdSshAgent(
        system: PlacesSystem.macos,
        run: answering(0, '/var/run/x/Listeners\n'),
      ),
      '/var/run/x/Listeners',
    );
    expect(asked, ['/bin/launchctl getenv SSH_AUTH_SOCK']);
    expect(
      await launchdSshAgent(
        system: PlacesSystem.macos,
        run: answering(0, '\n'),
      ),
      isNull,
    );
    expect(
      await launchdSshAgent(
        system: PlacesSystem.macos,
        run: answering(1, '/var/run/x/Listeners'),
      ),
      isNull,
    );
    expect(
      await launchdSshAgent(
        system: PlacesSystem.macos,
        run: (_, _) async => throw const ProcessException('launchctl', []),
      ),
      isNull,
    );
  });

  test("the language is the system's when the system has it", () {
    expect(
      consoleLanguage(
        const Locale('ru', 'RU'),
        localeExists: (name) => name == 'ru_RU.UTF-8',
      ),
      'ru_RU.UTF-8',
    );
  });

  /// A language with another country's region names a locale nobody has; so
  /// does a language with no region, and no language at all.
  test('a language the system has no locale for is the one every Mac has', () {
    expect(
      consoleLanguage(const Locale('en', 'KZ'), localeExists: (_) => false),
      'en_US.UTF-8',
    );
    expect(
      consoleLanguage(const Locale('ru'), localeExists: (_) => true),
      'en_US.UTF-8',
    );
    expect(consoleLanguage(null, localeExists: (_) => true), 'en_US.UTF-8');
  });

  test("the system's locales are the folders of /usr/share/locale", () {
    expect(systemHasLocale('en_US.UTF-8'), isTrue);
    expect(systemHasLocale('xx_XX.UTF-8'), isFalse);
  }, tags: 'macos');

  /// The installer's link first, and the shell is not asked when it is there.
  test("claude is the installer's link when there is one", () async {
    var asked = 0;
    final locator = AgentLocator(
      home: '/Users/o',
      shell: '/bin/zsh',
      isExecutable: (path) => path == '/Users/o/.local/bin/claude',
      ask: (shell, arguments, {required patience}) async {
        asked += 1;
        return '/opt/homebrew/bin/claude';
      },
    );

    expect(await locator.find(), '/Users/o/.local/bin/claude');
    expect(asked, 0);
  });

  test(
    'claude is what the shell finds as a terminal when there is no link',
    () async {
      final asked = <String>[];
      final locator = AgentLocator(
        home: '/Users/o',
        shell: '/bin/zsh',
        isExecutable: (path) => path == '/opt/homebrew/bin/claude',
        ask: (shell, arguments, {required patience}) async {
          asked.add('$shell ${arguments.join(' ')} within $patience');
          return 'saqlume-answer:/opt/homebrew/bin/claude';
        },
      );

      expect(await locator.find(), '/opt/homebrew/bin/claude');
      expect(asked, [
        '/bin/zsh -i -l -c printf "%s%s\\n" saqlume-answer: '
            '"\$(command -v claude)" within 0:00:05.000000',
      ]);
      expect(locator.shell, '/bin/zsh');
    },
  );

  /// Codex is looked for as Claude Code is, by its own name.
  test('codex is looked for by its name', () async {
    final asked = <String>[];
    final locator = AgentLocator(
      home: '/Users/o',
      shell: '/bin/zsh',
      program: 'codex',
      isExecutable: (path) {
        asked.add(path);
        return path == '/opt/homebrew/bin/codex';
      },
      ask: (shell, arguments, {required patience}) async {
        asked.add(arguments.join(' '));
        return 'saqlume-answer:/opt/homebrew/bin/codex';
      },
    );

    expect(await locator.find(), '/opt/homebrew/bin/codex');
    expect(asked, [
      '/Users/o/.local/bin/codex',
      '-i -l -c printf "%s%s\\n" saqlume-answer: "\$(command -v codex)"',
      '/opt/homebrew/bin/codex',
    ]);
  });

  /// Homebrew's line on the owner's Mac is in `.zshrc`, which a login shell
  /// alone never reads.
  test('a codex only .zshrc puts on the PATH is found', () async {
    final bin = Directory('${room.path}/bin')..createSync();
    script('bin/codex', '#!/bin/sh\n');
    File('${room.path}/.zshrc').writeAsStringSync(
      'echo hello from zshrc\nexport PATH=${bin.path}:\$PATH\n',
    );
    final shell = script(
      'zsh-here',
      '#!/bin/sh\nexport ZDOTDIR=${room.path}\nexec /bin/zsh "\$@"\n',
    );

    // A terminal's shell given more than the window's five seconds: beside
    // other builds it took longer to start, the locator fell back to a login
    // shell that never reads .zshrc, and found Homebrew's codex on the PATH
    // this process was given. This case is about .zshrc, not the patience.
    final locator = AgentLocator(
      home: room.path,
      shell: shell,
      program: 'codex',
      patience: shellPatience,
    );

    expect(await locator.find(), '${bin.path}/codex');
  }, tags: 'macos');

  /// An alias or a function is a word, not a program this side can start.
  test(
    'what the shell says is taken only as a program that is there',
    () async {
      Future<String?> find(
        bool Function(String path) isExecutable,
        String? said,
      ) => AgentLocator(
        home: '/Users/o',
        shell: '/bin/zsh',
        isExecutable: isExecutable,
        ask: (shell, arguments, {required patience}) async => said,
      ).find();

      expect(
        await find(
          (path) => path != '/Users/o/.local/bin/claude',
          'claude: aliased to c2',
        ),
        isNull,
      );
      expect(
        await find(
          (path) => path == '/Users/o/.local/bin/claude-old',
          '/opt/homebrew/bin/claude',
        ),
        isNull,
      );
      expect(await find((_) => false, null), isNull);
    },
  );

  /// The path is kept while it stays a program: a second console asks no
  /// shell. An update that moves `claude` makes the next look ask again.
  test(
    'a found claude that stops being executable is looked for again',
    () async {
      var programs = {'/opt/homebrew/bin/claude'};
      var answer = '/opt/homebrew/bin/claude';
      var asked = 0;
      final locator = AgentLocator(
        home: '/Users/o',
        shell: '/bin/zsh',
        isExecutable: (path) => programs.contains(path),
        ask: (shell, arguments, {required patience}) async {
          asked += 1;
          return 'saqlume-answer:$answer';
        },
      );

      expect(await locator.find(), '/opt/homebrew/bin/claude');
      expect(await locator.find(), '/opt/homebrew/bin/claude');
      expect(asked, 1);

      programs = {'/usr/local/bin/claude'};
      answer = '/usr/local/bin/claude';
      expect(await locator.find(), '/usr/local/bin/claude');
      expect(asked, 2);

      programs = {'/usr/local/bin/claude', '/Users/o/.local/bin/claude'};
      expect(await locator.find(), '/Users/o/.local/bin/claude');
      expect(asked, 2);
    },
  );

  /// A profile that hangs must not hang the console: the shell is killed at
  /// the patience and nothing is found.
  test(
    'a login shell that says nothing in five seconds finds no claude',
    () async {
      // A nap no other process on this Mac takes, to find this one by.
      final nap = '30.$pid';
      final shell = script('slow-profile', '#!/bin/sh\nexec /bin/sleep $nap\n');
      final locator = AgentLocator(
        home: room.path,
        shell: shell,
        patience: const Duration(milliseconds: 500),
      );
      final clock = Stopwatch()..start();

      expect(await locator.find(), isNull);
      expect(clock.elapsed, lessThan(const Duration(seconds: 5)));
      expect(
        await stillRunning('sleep $nap'),
        isFalse,
        reason: 'the shell is killed, not left to sleep',
      );
    },
  );

  /// A profile can greet the owner before the shell answers.
  test(
    "a login shell's answer is its last line, whatever its profile says first",
    () async {
      final shell = script('talking-profile', r'''
#!/bin/sh
echo 'Welcome back'
printf '  /opt/homebrew/bin/claude  \n\n'
''');

      expect(
        await askLoginShell(shell, const [
          '-l',
          '-c',
          'command -v claude',
        ], patience: shellPatience),
        '/opt/homebrew/bin/claude',
      );
    },
  );

  group("the shell's ssh agent", () {
    Map<String, String> parent(String home) => {
      'HOME': home,
      'ZDOTDIR': home,
      'PATH': '/usr/bin:/bin',
      'SSH_AUTH_SOCK': '/agent/of/whoever/started/the/window',
    };

    test('is the one .zshrc sets', () async {
      File(
        '${room.path}/.zshrc',
      ).writeAsStringSync('echo chatter\nexport SSH_AUTH_SOCK=/from/zshrc\n');
      expect(
        await shellSshAgent(
          shell: '/bin/zsh',
          launchd: '/launchd/agent',
          parent: parent(room.path),
          // A case about the profile, not the app's patience.
          patience: shellPatience,
        ),
        '/from/zshrc',
      );
    }, tags: 'macos');

    test("is launchd's when the profile leaves it", () async {
      expect(
        await shellSshAgent(
          shell: '/bin/zsh',
          launchd: '/launchd/agent',
          parent: parent(room.path),
          // A case about the profile, not the app's patience.
          patience: shellPatience,
        ),
        '/launchd/agent',
      );
    }, tags: 'macos');

    test("is none without launchd's, not the window's", () async {
      expect(
        await shellSshAgent(
          shell: '/bin/zsh',
          launchd: null,
          parent: parent(room.path),
          // A case about the profile, not the app's patience.
          patience: shellPatience,
        ),
        isNull,
      );
    }, tags: 'macos');

    test("is launchd's when the shell says nothing", () async {
      final failing = script('silent-shell', '#!/bin/sh\nexit 1\n');
      expect(
        await shellSshAgent(
          shell: failing,
          launchd: '/launchd/agent',
          parent: parent(room.path),
        ),
        '/launchd/agent',
      );
    });
  });

  test('a login shell that fails or cannot start says nothing', () async {
    final failing = script('failing-profile', r'''
#!/bin/sh
echo /opt/homebrew/bin/claude
exit 1
''');
    const patience = Duration(seconds: 5);

    expect(await askLoginShell(failing, const [], patience: patience), isNull);
    expect(
      await askLoginShell(
        '${room.path}/no-shell',
        const [],
        patience: patience,
      ),
      isNull,
    );
  });

  test('a program is a regular file with an execute bit', () {
    final program = script('program', '#!/bin/sh\n');
    final text = File('${room.path}/text')..writeAsStringSync('x');
    final link = Link('${room.path}/link')..createSync(program);

    expect(isExecutableFile(program), isTrue);
    expect(isExecutableFile(link.path), isTrue, reason: 'through the link');
    expect(isExecutableFile(text.path), isFalse);
    expect(isExecutableFile(room.path), isFalse, reason: 'a folder');
    expect(isExecutableFile('${room.path}/nothing'), isFalse);
  });

  test("it is the job's working folder", () async {
    state('6ed36178', '{"cwd": "/work/app", "name": "x"}');

    expect(await jobFolder('6ed36178', home: room.path), '/work/app');
  });

  /// A job that entered a worktree keeps `cwd` at the checkout it started
  /// in: a record it wrote in the worktree did not open from the checkout
  /// (`8bbd5761`, the owner, 2026-11-04).
  test('a job in a worktree works in the worktree while it is there', () async {
    final worktree = Directory('${room.path}/app/.claude/worktrees/w')
      ..createSync(recursive: true);
    Future<String?> folder() => jobFolder('6ed36178', home: room.path);

    state(
      '6ed36178',
      '{"cwd": "/work/app", "worktreePath": "${worktree.path}"}',
    );
    expect(await folder(), worktree.path);

    worktree.deleteSync();
    expect(await folder(), '/work/app', reason: 'the worktree is gone');
    state('6ed36178', '{"cwd": "/work/app", "worktreePath": "w"}');
    expect(await folder(), '/work/app', reason: 'not from the root');
    state('6ed36178', '{"cwd": "/work/app", "worktreePath": 7}');
    expect(await folder(), '/work/app');
  });

  group('a job that went into a worktree by cd', () {
    const session = 'c0741cee-7b7e-4de4-a737-6601575adfde';
    late String repo;
    late String worktree;
    late File transcript;

    setUp(() {
      repo = '${room.path}/repo';
      worktree = '$repo/.claude/worktrees/stage4-2';
      Directory('$repo/.git/worktrees/stage4-2').createSync(recursive: true);
      Directory('$worktree/app').createSync(recursive: true);
      File('$worktree/.git')
          .writeAsStringSync('gitdir: $repo/.git/worktrees/stage4-2\n');
      final folder = repo.replaceAll(RegExp('[^A-Za-z0-9]'), '-');
      transcript = File('${room.path}/.claude/projects/$folder/$session.jsonl')
        ..createSync(recursive: true);
      state('6ed36178', '{"cwd": "$repo", "resumeSessionId": "$session"}');
    });

    String record(String cwd, [String text = 'x']) =>
        '{"type":"user","cwd":"$cwd","message":{"content":"$text"}}\n';
    Future<String?> folder() => jobFolder('6ed36178', home: room.path);

    /// «если сессия работает в worktree, то файлы в первую очередь смотреть
    /// надо в ней … а вот если нет в worktree, то в основной» (the owner,
    /// 2026-11-13).
    test('works in the worktree its last record names', () async {
      transcript.writeAsStringSync(record(repo) + record(worktree));
      expect(await folder(), worktree);

      transcript.writeAsStringSync(
        record('$worktree/app'),
        mode: FileMode.append,
      );
      expect(await folder(), worktree, reason: 'from a folder in it');

      transcript.writeAsStringSync(record('$repo/app'), mode: FileMode.append);
      expect(await folder(), repo, reason: 'back in the checkout');
    });

    test('takes no cwd from the words of the conversation', () async {
      final words = record(
        repo,
        r'see \"cwd\":\"'
        '$worktree'
        r'\"',
      );
      transcript.writeAsStringSync(
        '${record(worktree)}$words{"type":"summary"}\n',
      );
      expect(await folder(), repo);
    });

    test(
      'works in the checkout for a worktree of another repository',
      () async {
        final other = '${room.path}/other/.claude/worktrees/w';
        Directory('${room.path}/other/.git/worktrees/w')
            .createSync(recursive: true);
        Directory(other).createSync(recursive: true);
        File('$other/.git')
            .writeAsStringSync('gitdir: ${room.path}/other/.git/worktrees/w\n');
        transcript.writeAsStringSync(record(other));
        expect(await folder(), repo);
      },
    );

    test('works in the checkout with no transcript to read', () async {
      expect(await folder(), repo, reason: 'no transcript');
      state('6ed36178', '{"cwd": "$repo", "resumeSessionId": "../../x"}');
      transcript.writeAsStringSync(record(worktree));
      expect(await folder(), repo, reason: 'a session of the wrong shape');
      state('6ed36178', '{"cwd": "$repo", "sessionId": "$session"}');
      expect(await folder(), worktree, reason: 'by sessionId as well');
    });

    test('reads only the end of the transcript', () async {
      transcript.writeAsStringSync(record(worktree) + record(repo, 'y' * 2000));
      expect(
        await liveWorktree(transcript.path, checkout: repo, reach: 1000),
        isNull,
        reason: 'the one record in reach is cut, and the earlier one is out',
      );
      expect(
        await liveWorktree(transcript.path, checkout: repo, reach: 1 << 20),
        isNull,
      );
      transcript.writeAsStringSync(record(worktree), mode: FileMode.append);
      expect(
        await liveWorktree(transcript.path, checkout: repo, reach: 1000),
        worktree,
      );
    });

    /// Claude Code moves the transcript of a conversation that went into a
    /// worktree under the worktree's own folder of `projects`: a file of the
    /// worktree did not open from the checkout (`hisbible`, the owner,
    /// 2026-11-15).
    test('finds its transcript moved under the worktree', () async {
      final moved = File(
        '${room.path}/.claude/projects/'
        '${worktree.replaceAll(RegExp('[^A-Za-z0-9]'), '-')}/$session.jsonl',
      )..createSync(recursive: true);
      transcript.deleteSync();
      moved.writeAsStringSync(record(repo) + record('$worktree/app'));
      final other = File('${room.path}/.claude/projects/-other/$session.jsonl')
        ..createSync(recursive: true);
      other.writeAsStringSync(record(repo));
      other.setLastModifiedSync(DateTime(2020));
      expect(await folder(), worktree, reason: 'the newest of the two');

      moved.deleteSync();
      expect(await folder(), repo, reason: 'the older one names the checkout');
      other.writeAsStringSync(record(worktree), mode: FileMode.append);
      expect(await folder(), worktree, reason: 'only the older one is left');
      other.deleteSync();
      expect(await folder(), repo, reason: 'none is left');
    });

    test('reads further back past a long record with no cwd', () async {
      transcript.writeAsStringSync(
        '${record(worktree)}{"type":"x","text":"${'z' * 100000}"}\n',
      );
      expect(await folder(), worktree);
    });
  });

  /// No path is made of a word that is not a job's: `../../etc` would read
  /// `<home>/etc/state.json`, and that file is there.
  test('nothing without a folder from the root', () async {
    Future<String?> folder() => jobFolder('6ed36178', home: room.path);

    expect(await folder(), isNull, reason: 'no file');
    state('6ed36178', 'not json');
    expect(await folder(), isNull);
    state('6ed36178', '{"name": "x"}');
    expect(await folder(), isNull);
    state('6ed36178', '{"cwd": "work/app"}');
    expect(await folder(), isNull);
    state('6ed36178', '["/work/app"]');
    expect(await folder(), isNull, reason: 'not an object');
    File('${room.path}/etc/state.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{"cwd": "/work/app"}');
    expect(await jobFolder('../../etc', home: room.path), isNull);
  });

  test('a state file larger than 256 KiB is not read', () async {
    state('6ed36178', '{"cwd": "/work/app", "pad": "${'x' * (256 * 1024)}"}');

    expect(await jobFolder('6ed36178', home: room.path), isNull);
  });

  test('a job is kept while its state file is there', () {
    expect(jobStateExists('6ed36178', home: room.path), isFalse);
    state('6ed36178', '{}');
    expect(jobStateExists('6ed36178', home: room.path), isTrue);
    File('${room.path}/etc/state.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('{}');
    expect(jobStateExists('../../etc', home: room.path), isFalse);
  });

  test('the viewer is claude attach with the job, in home', () {
    final spawn = attachSpawn(
      claude: '/Users/o/.local/bin/claude',
      job: 'b7a261de',
      home: '/Users/o',
      environment: const {'TERM': 'xterm-256color'},
      columns: 120,
      rows: 40,
    );

    expect(spawn.executable, '/Users/o/.local/bin/claude');
    expect(spawn.arguments, ['attach', 'b7a261de']);
    expect(spawn.workingDirectory, '/Users/o');
    expect(spawn.environment, {'TERM': 'xterm-256color'});
    expect((spawn.columns, spawn.rows), (120, 40));
  });

  test('a job name of the wrong shape builds no command line', () {
    for (final job in ['--help', 'b7a261de; rm -rf ~', '']) {
      expect(
        () => attachSpawn(
          claude: '/Users/o/.local/bin/claude',
          job: job,
          home: '/Users/o',
          environment: const {},
          columns: 80,
          rows: 24,
        ),
        throwsArgumentError,
        reason: job,
      );
    }
  });

  test('a launch is claude --bg in its folder, under its login', () {
    final spawn = launchSpawn(
      claude: '/Users/o/.local/bin/claude',
      request: const LaunchRequest(
        folder: '/Users/o/p',
        storage: '/Users/o/.claude-auth-1',
      ),
      environment: const {'TERM': 'xterm-256color', 'LANG': 'ru_RU.UTF-8'},
      columns: 120,
      rows: 40,
    );

    expect(spawn.executable, '/Users/o/.local/bin/claude');
    expect(spawn.arguments, ['--bg']);
    expect(spawn.workingDirectory, '/Users/o/p');
    expect(spawn.environment, {
      'TERM': 'xterm-256color',
      'LANG': 'ru_RU.UTF-8',
      'CLAUDE_SECURESTORAGE_CONFIG_DIR': '/Users/o/.claude-auth-1',
    });
    expect((spawn.columns, spawn.rows), (120, 40));
  });

  /// `--settings` with the theme alone: Claude Code lays it over the user's
  /// own settings for that session and writes nothing back.
  test('a launch with a theme asks for it in --settings, after the name', () {
    final spawn = launchSpawn(
      claude: '/Users/o/.local/bin/claude',
      request: const LaunchRequest(
        folder: '/Users/o/p',
        storage: '',
        name: 'p-2',
      ),
      environment: const {'TERM': 'xterm-256color'},
      columns: 80,
      rows: 24,
      theme: 'custom:saqlume-dark',
    );

    expect(spawn.arguments, [
      '--bg',
      '--name=p-2',
      '--settings',
      '{"theme":"custom:saqlume-dark"}',
    ]);
  });

  /// The helper's `saqlume-run` under the case's home, its mode [mode].
  String runBin(String mode) {
    final file = File(saqlumeRunBinPath(room.path))
      ..createSync(recursive: true)
      ..writeAsStringSync('#!/bin/sh\n');
    Process.runSync('/bin/chmod', [mode, file.path]);
    return file.path;
  }

  ConsoleSpawn launchIn(Map<String, String> environment, {String? theme}) =>
      launchSpawn(
        claude: '/Users/o/.local/bin/claude',
        request: const LaunchRequest(folder: '/Users/o/p', storage: ''),
        environment: environment,
        columns: 80,
        rows: 24,
        theme: theme,
        runBin: saqlumeRunBin(room.path),
      );

  /// Decision 149, §3: the job's own settings carry the path, beside the
  /// theme. Claude Code puts `env` of its settings in its own process, so
  /// the agent's Bash, hooks and MCP server see it; the flag lies in the
  /// job's `respawnFlags` and lives through a respawn (probe 2026-12-14).
  test("a launch names the helper's saqlume-run in --settings env", () {
    final path = runBin('755');

    expect(launchIn(const {}, theme: 'custom:saqlume').arguments, [
      '--bg',
      '--settings',
      jsonEncode({
        'theme': 'custom:saqlume',
        'env': {'SAQLUME_RUN_BIN': path},
      }),
    ]);
    expect(launchIn(const {}).arguments, [
      '--bg',
      '--settings',
      jsonEncode({
        'env': {'SAQLUME_RUN_BIN': path},
      }),
    ]);
  });

  test('a saqlume-run that is not there or not runnable is not named', () {
    expect(saqlumeRunBin(room.path), isNull);
    expect(launchIn(const {}, theme: 'custom:saqlume').arguments, [
      '--bg',
      '--settings',
      '{"theme":"custom:saqlume"}',
    ]);
    runBin('644');
    expect(saqlumeRunBin(room.path), isNull);
    expect(launchIn(const {}).arguments, ['--bg']);
    Directory(saqlumeRunBinPath(room.path)).parent.deleteSync(recursive: true);
    Directory(saqlumeRunBinPath(room.path)).createSync(recursive: true);
    expect(saqlumeRunBin(room.path), isNull);
  });

  test('a runnable saqlume-run is named by its path', () {
    final path = runBin('700');
    expect(saqlumeRunBin(room.path), path);
  });

  /// Task 456: the helper stands under another `XDG_DATA_HOME` than the
  /// window's.
  test("on Linux it is the installed helper's, never the window's own", () {
    final own = runBin('755');
    final linux = NativeControl.linux = LinuxHost(
      places: Places.forHome(room.path),
      environment: {'HOME': room.path},
      memory: WindowMemoryFile('${room.path}/window.json'),
    );
    addTearDown(() => NativeControl.linux = null);
    expect(saqlumeRunBin(room.path), own, reason: 'no helper installed');

    linux.helperFolders = HelperFolders(
      data: '${room.path}/alt/saqlume',
      logs: '${room.path}/alt-state/saqlume',
    );
    expect(saqlumeRunBin(room.path), isNull, reason: 'not laid out there');
    final theirs = runBin('755');
    expect(theirs, '${room.path}/alt/saqlume/bin/saqlume-run');
    expect(saqlumeRunBin(room.path), theirs);
  });

  /// Decision 149, р1.8: a `claude --bg` that starts the shared daemon hands
  /// the daemon its environment, and the daemon hands it to every job.
  test('the launch itself never carries the variable', () {
    runBin('755');
    final spawn = launchIn(const {
      'TERM': 'xterm-256color',
      'SAQLUME_RUN_BIN': '/elsewhere/saqlume-run',
    });

    expect(spawn.environment, {
      'TERM': 'xterm-256color',
      'CLAUDE_SECURESTORAGE_CONFIG_DIR': '',
    });
  });

  /// Probe 2026-11-21: `claude -p -- "-reply with the single word yes"`
  /// answered `yes`, so `--` ends the options and a leading dash is no flag.
  test('a prompt is the last argument, after --, in one piece', () {
    for (final prompt in [
      'Lead epic 3 "Pay": read it',
      'two\nlines "quoted" and \'single\'',
      '-starts with a dash',
      '--also-not-a-flag',
    ]) {
      final spawn = launchSpawn(
        claude: '/Users/o/.local/bin/claude',
        request: LaunchRequest(
          folder: '/Users/o/p',
          storage: '',
          name: 'p-2',
          prompt: prompt,
        ),
        environment: const {},
        columns: 80,
        rows: 24,
        theme: 'custom:saqlume-dark',
      );

      expect(spawn.arguments, [
        '--bg',
        '--name=p-2',
        '--settings',
        '{"theme":"custom:saqlume-dark"}',
        '--',
        prompt,
      ], reason: prompt);
    }
  });

  test('a launch without a prompt has no -- either', () {
    final spawn = launchSpawn(
      claude: '/Users/o/.local/bin/claude',
      request: const LaunchRequest(folder: '/Users/o/p', storage: ''),
      environment: const {},
      columns: 80,
      rows: 24,
    );

    expect(spawn.arguments, ['--bg']);
  });

  test('a prompt is part of what makes a launch the same launch', () {
    const plain = LaunchRequest(folder: '/Users/o/p', storage: '');
    const asked = LaunchRequest(folder: '/Users/o/p', storage: '', prompt: 'a');
    final again = LaunchRequest(
      folder: ['/Users/o', 'p'].join('/'),
      storage: '',
      prompt: 'a',
    );

    expect(again, asked);
    expect(again.hashCode, asked.hashCode);
    expect(asked, isNot(plain));
  });

  /// The variable is there and empty: Claude Code reads that as its own
  /// login, and a value the app was started with does not leak through.
  test('a launch under the shared login says an empty storage', () {
    final spawn = launchSpawn(
      claude: '/Users/o/.local/bin/claude',
      request: const LaunchRequest(folder: '/Users/o/p', storage: ''),
      environment: const {
        'TERM': 'xterm-256color',
        'CLAUDE_SECURESTORAGE_CONFIG_DIR': '/Users/o/.claude-auth-2',
      },
      columns: 80,
      rows: 24,
    );

    expect(spawn.environment, {
      'TERM': 'xterm-256color',
      'CLAUDE_SECURESTORAGE_CONFIG_DIR': '',
    });
  });

  /// Line 1 of the review focus: one argument after `=`, with no shell to
  /// quote for, so a name starting with `-` is no flag of its own.
  test('a launch with a name says it in one argument, as it is', () {
    for (final name in ['saqlume-2', 'My Projects', 'проекты', '-draft', '/']) {
      final spawn = launchSpawn(
        claude: '/Users/o/.local/bin/claude',
        request: LaunchRequest(folder: '/Users/o/p', storage: '', name: name),
        environment: const {},
        columns: 80,
        rows: 24,
      );

      expect(spawn.arguments, ['--bg', '--name=$name'], reason: name);
    }
  });

  test('a name of the wrong shape builds no command line', () {
    for (final name in [
      '',
      ' p',
      'p ',
      'p\tq',
      'p\nq',
      'p\rq',
      'p\u2028q',
      'p\u200bq',
      '\x1b[31m',
    ]) {
      expect(isSessionName(name), isFalse, reason: name);
      expect(
        () => launchSpawn(
          claude: '/Users/o/.local/bin/claude',
          request: LaunchRequest(folder: '/Users/o/p', storage: '', name: name),
          environment: const {},
          columns: 80,
          rows: 24,
        ),
        throwsArgumentError,
        reason: name,
      );
    }
    for (final name in ['p', 'My Projects', 'проекты', '-draft', '/', 'p-2']) {
      expect(isSessionName(name), isTrue, reason: name);
    }
  });

  test('a launch from a folder that is no path builds no command line', () {
    for (final request in const [
      LaunchRequest(folder: 'p', storage: ''),
      LaunchRequest(folder: '', storage: ''),
      LaunchRequest(folder: '/Users/o/p', storage: '.claude-auth-1'),
    ]) {
      expect(
        () => launchSpawn(
          claude: '/Users/o/.local/bin/claude',
          request: request,
          environment: const {},
          columns: 80,
          rows: 24,
        ),
        throwsArgumentError,
        reason: '$request',
      );
    }
  });

  test('a launch is the same launch while its folder, login and name are', () {
    const request = LaunchRequest(folder: '/Users/o/p', storage: '');
    // Built at run time, so it is not the same constant as the one above.
    final folder = ['/Users/o', 'p'].join('/');
    final again = LaunchRequest(folder: folder, storage: '');

    expect(identical(again, request), isFalse);
    expect(again, request);
    expect(again.hashCode, request.hashCode);
    expect(LaunchRequest(folder: '$folder/q', storage: ''), isNot(request));
    expect(
      LaunchRequest(folder: folder, storage: '/Users/o/.claude-auth-1'),
      isNot(request),
    );
    expect(
      LaunchRequest(folder: folder, storage: '', name: 'p'),
      isNot(request),
    );
    expect(
      LaunchRequest(folder: folder, storage: '', name: 'p'),
      const LaunchRequest(folder: '/Users/o/p', storage: '', name: 'p'),
    );
    expect(
      LaunchRequest(folder: folder, storage: '', name: 'p').hashCode,
      const LaunchRequest(
        folder: '/Users/o/p',
        storage: '',
        name: 'p',
      ).hashCode,
    );
    expect('$request', 'LaunchRequest(/Users/o/p, shared)');
    expect(
      '${LaunchRequest(folder: folder, storage: '', name: 'p-2')}',
      'LaunchRequest(/Users/o/p, shared, p-2)',
    );
  });
}
