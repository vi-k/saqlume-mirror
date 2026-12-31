import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saqlume/agents/desk/agent_desk.dart';
import 'package:saqlume/agents/desk/capture_book.dart';
import 'package:saqlume/agents/desk/consent.dart';
import 'package:saqlume/agents/desk/privacy_prompt.dart';
import 'package:saqlume/agents/desk/run_book.dart';
import 'package:saqlume/agents/desk/run_journal.dart';
import 'package:saqlume/agents/desk/screen_capture.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/ipc/routine_calls.dart';
import 'package:saqlume/core/model/settings.dart';
import 'package:saqlume/core/native/native_control.dart';

import '../../support/fake_helper.dart';

void main() {
  late FakeHelper helper;
  late HelperClient client;
  late Directory root;
  late List<String> notes;
  late RunBook runs;
  late AgentRunPolicy policy;
  late AgentRunPolicy capturePolicy;
  late CaptureBook captures;
  late List<String> steps;
  final started = DateTime.utc(2026, 10, 19, 9, 15, 0, 250);
  final built = DateTime.utc(2026, 10, 19, 9, 14, 2);
  final taken = DateTime.utc(2026, 10, 19, 9, 20, 30, 125);

  setUp(() async {
    helper = FakeHelper();
    client = HelperClient(transport: helper, delay: helper.waitBeforeReconnect);
    addTearDown(client.disconnect);
    await client.connect();
    root = Directory.systemTemp.createTempSync('saqlume-desk-');
    addTearDown(() => root.deleteSync(recursive: true));
    notes = [];
    policy = AgentRunPolicy.ask;
    capturePolicy = AgentRunPolicy.allow;
    captures = CaptureBook(now: () => taken);
    addTearDown(captures.dispose);
    steps = [];
    runs = RunBook(
      journal: await RunJournal.open(Directory('${root.path}/runs')),
      consent: Consent(() => policy),
      spawn: (_, _, {required workingDirectory, required environment}) =>
          throw const ProcessException('nothing', [], 'no spawning here'),
      environment: SynchronousFuture(const {}),
      now: () => taken,
    );
    // Its journal writes with `chmod`; see run_book_test.dart.
    addTearDown(() async {
      await runs.settled;
      runs.dispose();
    });
  });

  AgentDesk deskWith({
    Future<Map<Object?, Object?>?> Function(String app, String? title)?
    findWindow,
    Future<Uint8List?> Function(int? windowId, int scale)? picture,
    DateTime? buildAt,
    bool mayRecord = true,
    PrivacyPromptBook? privacyPrompts,
    RoutineCalls? routine,
    DesktopPictures? desktop,
    Duration desktopWait = const Duration(seconds: 120),
    List<MonospaceFont> fonts = const [],
    List<CodeEditor> editors = const [],
  }) {
    final desk = AgentDesk(
      client: client,
      capture: ScreenCapture(
        recordingAllowed: () async => mayRecord,
        findWindow: findWindow ?? (_, _) async => null,
        picture: picture ?? (_, _) async => null,
        directory: Directory('${root.path}/captures'),
        now: () => taken,
      ),
      facts: AppFacts(
        pid: 4242,
        startedAt: started,
        buildAt: buildAt,
        version: '0.4.1',
      ),
      runs: runs,
      captures: captures,
      capturePolicy: () => capturePolicy,
      settled: () async => steps.add('settled'),
      note: notes.add,
      privacyPrompts: privacyPrompts,
      desktop: desktop,
      desktopWait: desktopWait,
      routine: () => routine,
      fonts: () async => fonts,
      editors: () async => editors,
    );
    desk.start();
    addTearDown(desk.dispose);
    return desk;
  }

  test('describe_app says which process and which build answers', () async {
    deskWith(buildAt: built);

    final answer = await helper.callTheWindow('describe_app', {});

    expect(answer, {
      'pid': 4242,
      'started_at': '2026-10-19T09:15:00.250Z',
      'build_at': '2026-10-19T09:14:02.000Z',
      'version': '0.4.1',
    });
  });

  test(
    'installed says the fonts, the standard one first, and the editors',
    () async {
      deskWith(
        fonts: const [
          (family: 'Fira Code', faces: [(weight: 300, name: 'Light')]),
          (family: 'Menlo', faces: [(weight: 700, name: 'Bold')]),
        ],
        editors: const [CodeEditor(id: 'zed', name: 'Zed', app: '/Zed.app')],
      );

      expect(await helper.callTheWindow('installed', {'kind': 'fonts'}), {
        'fonts': [
          for (final (family, weight, name) in [
            ('', 700, 'Bold'),
            ('Fira Code', 300, 'Light'),
            ('Menlo', 700, 'Bold'),
          ])
            {
              'family': family,
              'faces': [
                {'weight': weight, 'name': name},
              ],
            },
        ],
      });
      expect(await helper.callTheWindow('installed', {'kind': 'editors'}), {
        'editors': [
          {'id': 'zed', 'name': 'Zed'},
        ],
      });
      expect(await helper.callTheWindow('installed', {'kind': 'pets'}), {
        'error': 'request_failed',
      });
    },
  );

  /// A host that did not answer is not a computer without fonts: every font
  /// there is would be refused.
  test('no fonts found is no list of none', () async {
    deskWith();
    expect(await helper.callTheWindow('installed', {'kind': 'fonts'}), {
      'error': 'request_failed',
    });
  });

  test('a build nothing can date is said as null, not guessed', () async {
    deskWith();

    final answer = await helper.callTheWindow('describe_app', {});

    expect(answer, containsPair('build_at', null));
  });

  group('a periodic run (task 84)', () {
    // As the helper names a routine since task 426: by its key.
    const launch = {
      'project': '/Users/me/mail',
      'routine': 'check-mail',
      'run': 'check-mail-3',
      'agent': 'codex',
      'prompt': 'Run check-mail-3 of routine check-mail',
      'login': null,
      'model': 'gpt-6-luna',
    };

    test('its session is the window\'s to start, and a refusal goes back '
        'as its word', () async {
      final window = _Routine();
      deskWith(routine: window);
      expect(await helper.callTheWindow('routine_launch', launch), {});
      final order = window.launches.single;
      expect(order.run, 'check-mail-3');
      expect(order.agent.name, 'codex');
      expect(order.model, 'gpt-6-luna');
      expect(order.login, isNull);
      expect(order.name, 'mail@check-mail·3');

      // A run begun before the move apart, by a helper of before it.
      expect(
        await helper.callTheWindow('routine_launch', {
          for (final MapEntry(:key, :value) in launch.entries)
            if (key != 'routine' && key != 'run') key: value,
          'number': 7,
          'run': '7-3',
        }),
        {},
      );
      expect(window.launches.last.name, 'mail#7·3');

      // The project names its sessions itself (task 496).
      expect(
        await helper.callTheWindow('routine_launch', {
          ...launch,
          'name': 'm@check-mail·3',
        }),
        {},
      );
      expect(window.launches.last.name, 'm@check-mail·3');

      window.refusal = 'folder_not_trusted';
      expect(await helper.callTheWindow('routine_launch', launch), {
        'refused': 'folder_not_trusted',
      });
    });

    test(
      'its end the window takes on, or the helper ends the process',
      () async {
        final window = _Routine();
        deskWith(routine: window);
        final end = {
          'project': '/Users/me/mail',
          'routine': 'check-mail',
          'run': 'check-mail-3',
          'holder': 'claude abc',
          'idle': true,
          'process': {'pid': 42, 'start_time': 1000},
        };
        expect(await helper.callTheWindow('routine_end', end), {});
        expect(window.ends.single.idle, isTrue);
        expect(window.ends.single.process, (pid: 42, startTime: 1000));
        window.ending = false;
        expect(await helper.callTheWindow('routine_end', end), {
          'error': 'request_failed',
        });
      },
    );

    test('a command that goes in a terminal is given to the window '
        '(task 522)', () async {
      final window = _Routine();
      deskWith(routine: window);
      const call = {
        'project': '/Users/me/mail',
        'routine': 'check-mail',
        'title': 'Check mail',
        'run': 'check-mail-3',
        'place': 'bottom',
        'by': 'owner',
        'keeper': '/Applications/Saqlume.app/saqlume-run',
        'address': 'abc/check-mail/check-mail-3',
      };
      expect(await helper.callTheWindow('routine_terminal', call), {});
      expect(window.terminals.single.run, 'check-mail-3');

      window.refusal = 'no_folder';
      expect(await helper.callTheWindow('routine_terminal', call), {
        'refused': 'no_folder',
      });
      expect(
        await helper.callTheWindow('routine_terminal', {
          ...call,
          'address': r'$(id)',
        }),
        {'refused': 'unread'},
      );
      expect(window.terminals, hasLength(2));

      expect(
        await helper.callTheWindow('routine_terminal_end', {
          'project': '/Users/me/mail',
          'routine': 'check-mail',
          'run': 'check-mail-3',
        }),
        {},
      );
      expect(window.terminalEnds.single.run, 'check-mail-3');
      expect(await helper.callTheWindow('routine_terminal_end', const {}), {
        'error': 'request_failed',
      });
    });

    test('words for its session are said once the window typed them '
        '(task 399)', () async {
      final window = _Routine();
      deskWith(routine: window);
      final say = {
        'project': '/Users/me/mail',
        'routine': 'check-mail',
        'run': 'check-mail-3',
        'holder': 'claude abc',
        'text': 'Saqlume: go on',
        'process': {'pid': 42, 'start_time': 1000},
      };
      expect(await helper.callTheWindow('routine_say', say), {});
      final order = window.said.single;
      expect(order.holder, 'claude abc');
      expect(order.text, 'Saqlume: go on');
      expect(order.process, (pid: 42, startTime: 1000));
      window.saying = false;
      expect(await helper.callTheWindow('routine_say', say), {
        'error': 'request_failed',
      });
      expect(await helper.callTheWindow('routine_say', {...say, 'text': ''}), {
        'error': 'request_failed',
      });
      expect(window.said, hasLength(2), reason: 'no words, nothing asked');
    });

    test('words about a place a session holds are said once the window '
        'typed them (task 552)', () async {
      final window = _Routine();
      deskWith(routine: window);
      final say = {
        'holder': 'claude abc',
        'text': 'Saqlume: a place',
        'process': {'pid': 42, 'start_time': 1000},
      };
      expect(await helper.callTheWindow('session_say', say), {});
      final order = window.told.single;
      expect(order.holder, 'claude abc');
      expect(order.text, 'Saqlume: a place');
      expect(order.process, (pid: 42, startTime: 1000));
      window.saying = false;
      expect(await helper.callTheWindow('session_say', say), {
        'error': 'request_failed',
      });
      expect(await helper.callTheWindow('session_say', {...say, 'text': ''}), {
        'error': 'request_failed',
      });
      expect(window.told, hasLength(2), reason: 'no words, nothing asked');
    });

    test('session_go_on asks the window to tell a session an error stopped '
        'to go on', () async {
      final window = _Routine();
      deskWith(routine: window);
      const say = {
        'holder': 'claude abc',
        'episode': 'e1',
        'text': 'Saqlume: the limit has reset.',
      };
      expect(await helper.callTheWindow('session_go_on', say), {});
      final order = window.wentOn.single;
      expect(order.holder, 'claude abc');
      expect(order.episode, 'e1');
      expect(order.text, 'Saqlume: the limit has reset.');
      window.saying = false;
      expect(await helper.callTheWindow('session_go_on', say), {
        'error': 'request_failed',
      });
      expect(
        await helper.callTheWindow('session_go_on', {...say, 'episode': ''}),
        {'error': 'request_failed'},
      );
      expect(window.wentOn, hasLength(2), reason: 'no error, nothing asked');
    });

    test('with no window up both are no_window', () async {
      deskWith();
      expect(await helper.callTheWindow('routine_launch', launch), {
        'error': 'no_window',
      });
      expect(
        await helper.callTheWindow('routine_launch', {...launch, 'agent': 'x'}),
        {'error': 'request_failed'},
      );
    });
  });

  test('a call this window does not know is unknown_call', () async {
    deskWith();

    expect(await helper.callTheWindow('dance', {}), {'error': 'unknown_call'});
  });

  test('a prompt macOS shows goes on the plaque, answered at once, and its '
      'answer takes it off', () async {
    final book = PrivacyPromptBook();
    deskWith(privacyPrompts: book);

    final answer = await helper.callTheWindow('privacy_prompt', {
      'request': '87968.187',
      'service': 'kTCCServiceSystemPolicyAppData',
      'command': ['rm', '-rf', '~/Library/Containers/x'],
      'program': '/bin/rm',
      'session': {
        'id': 'claude-1',
        'name': 'tidy',
        'cwd': '~/work',
        'vendor': 'claude',
      },
    });

    expect(answer, isEmpty);
    expect(book.pending, hasLength(1));
    expect(book.pending.single.sessionId, 'claude-1');
    expect(book.pending.single.shownCommand, 'rm -rf ~/Library/Containers/x');

    final done = await helper.callTheWindow('privacy_prompt_done', {
      'request': '87968.187',
    });

    expect(done, isEmpty);
    expect(book.pending, isEmpty);
  });

  test('a prompt or an answer the window cannot read is refused and not '
      'told', () async {
    final book = PrivacyPromptBook();
    deskWith(privacyPrompts: book);

    final answer = await helper.callTheWindow('privacy_prompt', {
      'request': '1.1',
      'command': ['rm'],
    });
    final done = await helper.callTheWindow('privacy_prompt_done', {
      'request': 7,
    });

    expect(answer, {'error': 'request_failed'});
    expect(done, {'error': 'request_failed'});
    expect(book.pending, isEmpty);
    expect(notes, [
      startsWith('agent desk: privacy prompt unread'),
      'agent desk: privacy prompt answer unread: request 7',
    ]);
  });

  Map<String, Object?> session([String id = 'session-1']) => {
    'id': id,
    'name': 'saqlume',
    'cwd': '~/development/my/saqlume',
    'vendor': 'claude',
  };

  Map<String, Object?> runCall({String sessionId = 'session-1'}) => {
    'argv': ['flutter', 'test'],
    'cwd': root.path,
    'reason': 'run the tests',
    'session': session(sessionId),
  };

  test('a run the owner has not answered is awaiting_owner, at once', () async {
    deskWith();

    final answer = await helper.callTheWindow('run', runCall());

    final runId = answer['run_id']! as String;
    expect(answer, {'run_id': runId, 'status': 'awaiting_owner'});
    expect(runs.pending.single.runId, runId);
    expect(runs.pending.single.sessionCwd, '~/development/my/saqlume');
  });

  test('a fourth different command waiting is refused as too_many_waiting, '
      'and the window\'s journal says why', () async {
    deskWith();
    for (final word in ['one', 'two', 'three']) {
      final answer = await helper.callTheWindow('run', {
        ...runCall(),
        'argv': ['echo', word],
      });
      expect(answer['status'], 'awaiting_owner');
    }

    final refused = await helper.callTheWindow('run', {
      ...runCall(),
      'argv': ['echo', 'four'],
    });

    expect(refused, {'error': 'too_many_waiting'});
    expect(runs.pending, hasLength(3));
    expect(notes.last, contains('too_many_waiting'));
  });

  test('a run decided at once says so', () async {
    policy = AgentRunPolicy.deny;
    deskWith();

    final answer = await helper.callTheWindow('run', runCall());

    expect(answer['status'], 'denied');
  });

  test(
    'describe_run tells the run, leaving out what it does not have yet',
    () async {
      deskWith();
      final runId =
          (await helper.callTheWindow('run', runCall()))['run_id']! as String;

      final answer = await helper.callTheWindow('describe_run', {
        'run_id': runId,
        'session': session(),
      });

      expect(answer, {
        'run_id': runId,
        'status': 'awaiting_owner',
        'output_path': '${root.path}/runs/$runId.log',
      });
    },
  );

  test('a run that failed to start says when and why', () async {
    policy = AgentRunPolicy.allow;
    deskWith();
    final runId =
        (await helper.callTheWindow('run', runCall()))['run_id']! as String;

    final answer = await helper.callTheWindow('describe_run', {
      'run_id': runId,
      'session': session(),
    });

    expect(answer, {
      'run_id': runId,
      'status': 'spawn_failed',
      'output_path': '${root.path}/runs/$runId.log',
      'ended_at': '2026-10-19T09:20:30.125Z',
      'message': contains('no spawning here'),
    });
  });

  test('stop_run withdraws a run still waiting', () async {
    deskWith();
    final runId =
        (await helper.callTheWindow('run', runCall()))['run_id']! as String;

    final answer = await helper.callTheWindow('stop_run', {
      'run_id': runId,
      'session': session(),
    });

    expect(answer, containsPair('status', 'withdrawn'));
    expect(runs.pending, isEmpty);
  });

  test('another session\'s run is a run nobody knows', () async {
    deskWith();
    final runId =
        (await helper.callTheWindow('run', runCall()))['run_id']! as String;

    for (final call in ['describe_run', 'stop_run']) {
      expect(
        await helper.callTheWindow(call, {
          'run_id': runId,
          'session': session('session-2'),
        }),
        {'error': 'unknown_run'},
        reason: call,
      );
      expect(
        await helper.callTheWindow(call, {
          'run_id': 'run-nobody',
          'session': session(),
        }),
        {'error': 'unknown_run'},
        reason: call,
      );
    }
    expect(runs.pending.single.runId, runId, reason: 'not stopped');
  });

  test('a run call that does not read is request_failed', () async {
    deskWith();

    expect(await helper.callTheWindow('run', runCall()..remove('argv')), {
      'error': 'request_failed',
    });
    expect(await helper.callTheWindow('describe_run', {'session': session()}), {
      'error': 'request_failed',
    });
    expect(await helper.callTheWindow('stop_run', {'run_id': 'run-1'}), {
      'error': 'request_failed',
    });
    expect(runs.records, isEmpty);
  });

  test('a capture that cannot be taken is capture_failed', () async {
    deskWith();

    for (final call in <Map<String, Object?>>[
      // The host drew nothing.
      {},
      {'scale': 3},
      {'scale': 1.5},
      // A title names a window only of an app.
      {'title': 'iPhone 16'},
      {'app': 7},
      {'app': 'Simulator', 'title': 7},
    ]) {
      expect(await helper.callTheWindow('capture', call), {
        'error': 'capture_failed',
      }, reason: '$call');
    }
  });

  test('a capture answers the file, its size and the app it shows', () async {
    final asked = <(int?, int)>[];
    deskWith(
      buildAt: built,
      picture: (window, scale) async {
        asked.add((window, scale));
        return _pngHeader(1512 * scale, 982 * scale);
      },
    );

    // The helper sends the scale as a JSON number, which may read as 2.0.
    final answer = await helper.callTheWindow('capture', {'scale': 2.0});

    expect(asked, [(null, 2)]);
    final path = answer['path']! as String;
    expect(path, startsWith('${root.path}/captures/'));
    expect(path, endsWith('-screen.png'));
    expect(File(path).existsSync(), isTrue);
    expect(answer, {
      'path': path,
      'width': 3024,
      'height': 1964,
      'taken_at': '2026-10-19T09:20:30.125Z',
      'app_started': '2026-10-19T09:15:00.250Z',
      'app_build': '2026-10-19T09:14:02.000Z',
    });
  });

  test('without arguments the capture is the screen at scale 1', () async {
    final asked = <(int?, int)>[];
    deskWith(
      picture: (window, scale) async {
        asked.add((window, scale));
        return _pngHeader(1512, 982);
      },
    );

    expect(await helper.callTheWindow('capture', {}), contains('path'));
    expect(asked, [(null, 1)]);
  });

  Map<String, Object?> screenCall({
    Object? caller,
    bool ask = true,
    String? app,
    String? title,
  }) => {
    'app': ?app,
    'title': ?title,
    'scale': 1,
    'caller': caller ?? {'standing': 'own', 'session': session()},
    'ask': ask,
  };

  Future<Uint8List?> picture(int? window, int scale) async {
    steps.add(window == null ? 'taken' : 'taken $window');
    return _pngHeader(22 * scale, 22 * scale);
  }

  Future<Map<Object?, Object?>?> simulator(String app, String? title) async {
    steps.add('found $app ${title ?? '-'}');
    return {'id': 42, 'app': 'Simulator', 'title': 'iPhone 16'};
  }

  test('under allow a capture is taken without an ask', () async {
    deskWith(picture: picture);

    final answer = await helper.callTheWindow(
      'capture',
      screenCall(caller: {'standing': 'outside'}, ask: false),
    );

    expect(answer, contains('path'));
    expect(captures.pending, isEmpty);
    expect(steps, ['taken']);
  });

  test('an asked capture waits for the owner and then captures', () async {
    capturePolicy = AgentRunPolicy.ask;
    deskWith(picture: picture);

    final answer = helper.callTheWindow('capture', screenCall());
    await pumpEventQueue();

    expect(steps, isEmpty);
    expect(captures.pending.single.key, 'session:session-1');
    expect(captures.pending.single.subject, isA<ScreenSubject>());
    captures.settle('session:session-1', allow: true);

    expect(await answer, contains('path'));
    // The plaque goes before the picture is taken, so it is not in it.
    expect(steps, ['settled', 'taken']);
  });

  test('a window is found before the owner is asked, and the plaque names '
      'the very window that is taken', () async {
    capturePolicy = AgentRunPolicy.ask;
    deskWith(findWindow: simulator, picture: picture);

    final answer = helper.callTheWindow(
      'capture',
      screenCall(app: 'simulator', title: 'iphone'),
    );
    await pumpEventQueue();

    expect(steps, ['found simulator iphone']);
    final subject = captures.pending.single.subject as WindowSubject;
    expect(
      (subject.id, subject.app, subject.title),
      (42, 'Simulator', 'iPhone 16'),
    );
    captures.settle('session:session-1', allow: true);

    final path = (await answer)['path']! as String;
    expect(path, endsWith('-window.png'));
    expect(steps, ['found simulator iphone', 'settled', 'taken 42']);
  });

  test(
    'no window found is no_such_window, and the owner is not asked',
    () async {
      capturePolicy = AgentRunPolicy.ask;
      deskWith(findWindow: (_, _) async => null, picture: picture);

      expect(
        await helper.callTheWindow('capture', screenCall(app: 'Simulator')),
        {'error': 'no_such_window'},
      );
      expect(captures.pending, isEmpty);
      expect(steps, isEmpty);
    },
  );

  test('without the right to record the screen the agent hears '
      'screen_recording_needed', () async {
    PlatformException refusal() =>
        PlatformException(code: 'screen_recording_needed');
    capturePolicy = AgentRunPolicy.ask;
    deskWith(
      findWindow: (_, _) async => throw refusal(),
      picture: (_, _) async => throw refusal(),
    );

    // A window is looked for before the plaque: without the right macOS
    // tells no titles, and the owner is asked about nothing.
    expect(
      await helper.callTheWindow('capture', screenCall(app: 'Simulator')),
      {'error': 'screen_recording_needed'},
    );
    expect(captures.pending, isEmpty);

    // The screen has nothing to look for: the host says so as it takes it.
    final screen = helper.callTheWindow('capture', screenCall());
    await pumpEventQueue();
    captures.settle('session:session-1', allow: true);
    expect(await screen, {'error': 'screen_recording_needed'});
  });

  // Task 112: on Linux the window draws itself, and the screen or another
  // app's window is the owner's pick in KDE's dialog, whatever the policy.
  group('on Linux', () {
    late _Desktop desktop;
    setUp(() => desktop = _Desktop(steps));

    Future<Map<Object?, Object?>> picked(
      Future<Map<Object?, Object?>> answer,
      String? path,
    ) async {
      await pumpEventQueue();
      desktop.picking!.complete(path);
      return answer;
    }

    test('the window itself is drawn after the plaque under ask, at once '
        'under allow', () async {
      capturePolicy = AgentRunPolicy.ask;
      deskWith(desktop: desktop);
      final asked = helper.callTheWindow('capture', screenCall(app: 'Saqlume'));
      await pumpEventQueue();
      expect(captures.pending.single.subject, isA<WindowSubject>());
      captures.settle('session:session-1', allow: true);
      final answer = await asked;
      expect(answer['path'], endsWith('-window.png'));
      expect((answer['width'], answer['height']), (10, 10));
      expect(steps, ['settled', 'own 1']);

      capturePolicy = AgentRunPolicy.allow;
      steps.clear();
      expect(
        await helper.callTheWindow('capture', {
          ...screenCall(app: 'App.Saqlume'),
          'scale': 2,
        }),
        contains('path'),
      );
      expect(steps, ['own 2']);
    });

    for (final policy in [AgentRunPolicy.ask, AgentRunPolicy.allow]) {
      test('under $policy the screen is KDE\'s dialog, with no plaque, and '
          'the banner names who asks', () async {
        capturePolicy = policy;
        deskWith(desktop: desktop);
        final answer = await picked(
          helper.callTheWindow('capture', screenCall()),
          '/home/dev/Pictures/Screenshot_1.png',
        );
        expect(captures.pending, isEmpty);
        expect(answer['path'], endsWith('-screen.png'));
        expect(answer['path'], startsWith('${root.path}/captures/'));
        expect((answer['width'], answer['height']), (640, 400));
        expect(steps, [
          'asking session:session-1 ScreenSubject',
          'dialog',
          'asked',
          'read /home/dev/Pictures/Screenshot_1.png 1',
        ]);
      });
    }

    test('another app\'s window is the dialog too, the app only what the '
        'banner says', () async {
      deskWith(desktop: desktop);
      final answer = await picked(
        helper.callTheWindow('capture', {
          ...screenCall(app: 'Dolphin'),
          'scale': 2,
        }),
        '/p.png',
      );
      expect(answer['path'], endsWith('-window.png'));
      expect(steps, [
        'asking session:session-1 SoughtWindow Dolphin',
        'dialog',
        'asked',
        'read /p.png 2',
      ]);
    });

    test('turned down in the dialog is capture_denied', () async {
      deskWith(desktop: desktop);
      expect(
        await picked(helper.callTheWindow('capture', screenCall()), null),
        {'error': 'capture_denied'},
      );
      expect(steps.last, 'asked');
    });

    test('a dialog left open past the wait is closed, and the agent hears '
        'awaiting_owner', () async {
      deskWith(desktop: desktop, desktopWait: const Duration(milliseconds: 20));
      expect(await helper.callTheWindow('capture', screenCall()), {
        'error': 'awaiting_owner',
      });
      expect(steps, [
        'asking session:session-1 ScreenSubject',
        'dialog',
        'cancel',
        'asked',
      ]);
    });

    test('a portal that fails is capture_failed, and never denied', () async {
      capturePolicy = AgentRunPolicy.deny;
      deskWith(desktop: desktop);
      expect(await helper.callTheWindow('capture', screenCall()), {
        'error': 'capture_disabled',
      });
      expect(steps, isEmpty, reason: 'no dialog under «always deny»');

      capturePolicy = AgentRunPolicy.allow;
      desktop.failure = const CaptureFailure('portal');
      expect(await helper.callTheWindow('capture', screenCall()), {
        'error': 'capture_failed',
      });
      expect(steps.last, 'asked');
    });
  });

  group('without the right to record the screen', () {
    test('the agent hears so at once, and the owner reads it', () async {
      for (final policy in [AgentRunPolicy.ask, AgentRunPolicy.allow]) {
        capturePolicy = policy;
        deskWith(
          mayRecord: false,
          findWindow: (_, _) async => fail('no window is looked for'),
          picture: (_, _) async => fail('no picture is taken'),
        );

        expect(
          await helper.callTheWindow(
            'capture',
            screenCall(app: 'Simulator', title: 'iPhone 17'),
          ),
          {'error': 'screen_recording_needed'},
        );
        final told = captures.pending.single;
        expect(told.recordingMissing, isTrue);
        expect(told.key, 'session:session-1');
        expect(
          told.subject,
          isA<SoughtWindow>()
              .having((window) => window.app, 'app', 'Simulator')
              .having((window) => window.title, 'title', 'iPhone 17'),
        );
        captures.settle(told.key, allow: false);
      }
    });

    test('the screen is named as the screen', () async {
      capturePolicy = AgentRunPolicy.ask;
      deskWith(mayRecord: false);

      expect(await helper.callTheWindow('capture', screenCall()), {
        'error': 'screen_recording_needed',
      });
      expect(captures.pending.single.subject, isA<ScreenSubject>());
      captures.settle('session:session-1', allow: false);
    });

    test('«always deny» tells nobody', () async {
      capturePolicy = AgentRunPolicy.deny;
      deskWith(mayRecord: false);

      expect(await helper.callTheWindow('capture', screenCall()), {
        'error': 'capture_disabled',
      });
      expect(captures.pending, isEmpty);
    });
  });

  test('the window\'s setting decides, not the call\'s word', () async {
    // The owner moved the setting while the call was on its way.
    capturePolicy = AgentRunPolicy.ask;
    deskWith(picture: picture);

    final answer = helper.callTheWindow('capture', screenCall(ask: false));
    await pumpEventQueue();

    expect(captures.pending, hasLength(1));
    captures.settle('session:session-1', allow: true);
    expect(await answer, contains('path'));
  });

  test('an unanswered capture answers awaiting_owner', () async {
    capturePolicy = AgentRunPolicy.ask;
    deskWith(picture: picture);

    final answer = helper.callTheWindow('capture', screenCall());
    await pumpEventQueue();
    captures.sessionsLeft({});

    expect(await answer, {'error': 'awaiting_owner'});
    expect(steps, isEmpty);
  });

  test('a denied capture answers capture_denied', () async {
    capturePolicy = AgentRunPolicy.ask;
    deskWith(picture: picture);

    final answer = helper.callTheWindow('capture', screenCall());
    await pumpEventQueue();
    captures.settle('session:session-1', allow: false);

    expect(await answer, {'error': 'capture_denied'});
    expect(steps, isEmpty);
  });

  test(
    'never, set while the call was on its way, is capture_disabled',
    () async {
      capturePolicy = AgentRunPolicy.deny;
      deskWith(findWindow: simulator, picture: picture);

      expect(await helper.callTheWindow('capture', screenCall()), {
        'error': 'capture_disabled',
      });
      // Never is said before a window is looked for.
      expect(
        await helper.callTheWindow('capture', screenCall(app: 'Simulator')),
        {'error': 'capture_disabled'},
      );
      expect(captures.pending, isEmpty);
      expect(steps, isEmpty);
    },
  );

  test('a caller that does not read is capture_failed', () async {
    capturePolicy = AgentRunPolicy.ask;
    deskWith(picture: picture);

    expect(
      await helper.callTheWindow(
        'capture',
        screenCall(caller: {'standing': 'foreign'}),
      ),
      {'error': 'capture_failed'},
    );
    expect(captures.pending, isEmpty);
  });

  test('an answer the helper refuses is noted, and the next call still '
      'answered', () async {
    deskWith();
    helper.refuse(
      'app_call_done',
      code: 'unknown_call',
      message: 'No call is waiting under that id.',
    );

    await helper.callTheWindow('describe_app', {});
    await pumpEventQueue();

    expect(notes, [contains('unknown_call')]);
    expect(await helper.callTheWindow('dance', {}), {'error': 'unknown_call'});
  });

  test('a disposed desk answers nothing', () async {
    final desk = deskWith();
    await desk.dispose();

    final answered = helper.callTheWindow('describe_app', {});
    await pumpEventQueue();

    var done = false;
    unawaited(answered.then((_) => done = true));
    await pumpEventQueue();
    expect(done, isFalse);
  });
}

/// The signature and the `IHDR` of a PNG of this size.
Uint8List _pngHeader(int width, int height) {
  final data = ByteData(33);
  const signature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  for (var i = 0; i < signature.length; i += 1) {
    data.setUint8(i, signature[i]);
  }
  data.setUint32(8, 13);
  for (final (i, letter) in 'IHDR'.codeUnits.indexed) {
    data.setUint8(12 + i, letter);
  }
  data.setUint32(16, width);
  data.setUint32(20, height);
  return data.buffer.asUint8List();
}

/// Linux's pictures (task 112): the window draws itself 10 × 10 points, and
/// KDE's dialog waits for [picking] to be completed.
final class _Desktop implements DesktopPictures {
  _Desktop(this.steps);

  final List<String> steps;
  Completer<String?>? picking;
  CaptureFailure? failure;

  @override
  Future<Uint8List> ownWindow(int scale) async {
    steps.add('own $scale');
    return _pngHeader(10 * scale, 10 * scale);
  }

  @override
  Future<String?> pick() {
    steps.add('dialog');
    if (failure case final failure?) return Future.error(failure);
    return (picking = Completer()).future;
  }

  @override
  Future<void> cancel() async {
    steps.add('cancel');
    picking?.complete(null);
  }

  @override
  Future<Uint8List> read(String path, int scale) async {
    steps.add('read $path $scale');
    return _pngHeader(640 * scale, 400 * scale);
  }

  @override
  void asking(CaptureCaller caller, CaptureSubject subject) => steps.add(
    [
      'asking ${caller.key}',
      subject.runtimeType,
      if (subject case SoughtWindow(:final app)) app,
    ].join(' '),
  );

  @override
  void asked(CaptureCaller caller) => steps.add('asked');
}

/// The window's side of a periodic run: what it was asked.
final class _Routine implements RoutineCalls {
  final launches = <RoutineLaunchOrder>[];
  final ends = <RoutineEndOrder>[];
  String? refusal;
  final said = <RoutineSayOrder>[];
  final told = <SessionSayOrder>[];
  var ending = true;
  var saying = true;

  @override
  Future<String?> launch(RoutineLaunchOrder order) async {
    launches.add(order);
    return refusal;
  }

  @override
  bool end(RoutineEndOrder order) {
    ends.add(order);
    return ending;
  }

  @override
  Future<bool> say(RoutineSayOrder order) async {
    said.add(order);
    return saying;
  }

  @override
  Future<bool> tell(SessionSayOrder order) async {
    told.add(order);
    return saying;
  }

  final wentOn = <SessionGoOnOrder>[];

  @override
  Future<bool> goOn(SessionGoOnOrder order) async {
    wentOn.add(order);
    return saying;
  }

  final terminals = <RoutineTerminalOrder>[];
  final terminalEnds = <RoutineTerminalEndOrder>[];

  @override
  Future<String?> terminal(RoutineTerminalOrder order) async {
    terminals.add(order);
    return refusal;
  }

  @override
  void terminalEnd(RoutineTerminalEndOrder order) => terminalEnds.add(order);
}
