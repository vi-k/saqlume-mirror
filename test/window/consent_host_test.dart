import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/agents/desk/capture_book.dart';
import 'package:saqlume/agents/desk/consent.dart';
import 'package:saqlume/agents/desk/privacy_prompt.dart';
import 'package:saqlume/agents/desk/run_book.dart';
import 'package:saqlume/agents/desk/run_journal.dart';
import 'package:saqlume/agents/desk/screen_capture.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/l10n/app_localizations.dart';

import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/run_book_disk.dart';
import '../support/snapshot_fixtures.dart';
import '../support/window_app.dart';

/// The consent plaque as the host hears of it, for the panel in a corner of
/// the screen while the window is hidden, and the owner's answers coming
/// back from that panel. `docs/records/2026-10-19-agent-capabilities-design.md`,
/// «Плашка запроса».
void main() {
  late FakeHelper helper;
  late FakeNativeHost native;
  late Directory root;
  late List<String> spawned;
  RunBook? book;
  late CaptureBook captures;
  final words = lookupAppLocalizations(const Locale('en'));

  setUp(() {
    helper = FakeHelper();
    native = FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
    root = Directory.systemTemp.createTempSync('saqlume-consent-host-');
    addTearDown(() => root.deleteSync(recursive: true));
    spawned = [];
    book = null;
  });

  /// Two sessions of the owner's, each in a terminal of its own.
  Map<String, Object?> twoSessions({String language = 'system'}) =>
      snapshotJson(
        settings: settingsJson(language: language),
        agents: [
          agentSessionJson(id: 'session-1', name: 'bench17', tty: 'ttys001'),
          agentSessionJson(id: 'session-2', name: 'saqlume', tty: 'ttys002'),
        ],
      );

  /// The window as `main` builds it, with a run book behind its controller.
  Future<RunBook> open(
    WidgetTester tester, {
    String language = 'system',
    PrivacyPromptBook? privacyPrompts,
  }) async {
    AppController? controller;
    final runs = (await tester.runAsync(
      () async => RunBook(
        journal: await RunJournal.open(Directory('${root.path}/runs')),
        consent: Consent(() => controller!.settings.agentRunPolicy),
        // Nothing is ever started: the attempt is what says the owner
        // allowed it.
        spawn:
            (executable, _, {required workingDirectory, required environment}) {
              spawned.add(executable);
              throw ProcessException(executable, const []);
            },
        environment: SynchronousFuture(const {}),
      ),
    ))!;
    addTearDown(runs.dispose);
    book = runs;
    captures = CaptureBook();
    addTearDown(captures.dispose);
    final opened = await openWindow(
      tester,
      helper,
      snapshot: twoSessions(language: language),
      runs: runs,
      captures: captures,
      privacyPrompts: privacyPrompts,
    );
    controller = opened.controller;
    return runs;
  }

  /// Lets the real file system finish what the book started.
  Future<void> settleDisk(WidgetTester tester) =>
      settleRunBook(tester, book, Directory('${root.path}/runs'));

  /// The agent's call, made in the case's own zone and not waited for.
  Future<RunRecord> ask(
    WidgetTester tester,
    RunBook runs, {
    String session = 'session-1',
    String? name = 'bench17',
    String? folder = '~/development/tez/app',
    List<String> argv = const ['sh', '/Users/owner/bench17/run.sh'],
    String reason = 'A series of measurements on the phone over Wi-Fi',
  }) async {
    unawaited(
      runs.ask(
        RunAsk(
          sessionId: session,
          sessionName: name,
          sessionCwd: folder,
          argv: argv,
          cwd: root.path,
          reason: reason,
        ),
      ),
    );
    final asked = runs.records.first;
    await settleDisk(tester);
    return asked;
  }

  /// What the host was told of the plaque, in order: a map of its lines, or
  /// null for none.
  List<Object?> plaquesTold() => [
    for (final call in native.calls)
      if (call.method == 'setConsentPlaque') call.arguments,
  ];

  bool askedForSettings() =>
      helper.requests.any((request) => request.type == 'change_setting');

  testWidgets('the host is told the plaque once, line by line, and nothing '
      'once it goes', (tester) async {
    final runs = await open(tester);
    expect(plaquesTold(), isEmpty, reason: 'nothing to take down yet');

    await ask(
      tester,
      runs,
      argv: const ['sh', '/Users/owner/bench17/run.sh', 'two words'],
    );

    expect(plaquesTold(), [
      {
        'sessionId': 'session-1',
        'title': words.consentAskNamedIn('bench17', '~/development/tez/app'),
        'command': "sh /Users/owner/bench17/run.sh 'two words'",
        'reason': words.consentReason(
          'A series of measurements on the phone over Wi-Fi',
        ),
        'remember': words.consentRemember,
        'deny': words.consentDeny,
        'allow': words.consentAllow,
        'tooltip': words.consentOpenSession,
        'tooLong': words.consentCommandTooLong,
        'armDelayMs': 700,
      },
    ]);

    // A snapshot changes nothing on the plaque, and the host is not told it
    // again every five seconds.
    helper.publish(twoSessions());
    await tester.pumpAndSettle();
    expect(plaquesTold(), hasLength(1));

    unawaited(runs.settle('session-1', allow: false));
    await settleDisk(tester);
    expect(plaquesTold(), hasLength(2));
    expect(plaquesTold().last, isNull);

    // Still nothing, told once.
    helper.publish(twoSessions());
    await tester.pumpAndSettle();
    expect(plaquesTold(), hasLength(2));
  });

  /// The count of the others and the second command of the same session are
  /// lines of the panel too, as they are of the window's plaque.
  testWidgets('the others waiting and the other commands of the session are '
      'told with it', (tester) async {
    final runs = await open(tester);
    await ask(tester, runs);
    await ask(tester, runs, argv: const ['make', 'second']);
    await ask(tester, runs, session: 'session-2', name: 'saqlume');

    final told = plaquesTold();
    expect(told, hasLength(3));
    final last = told.last! as Map;
    expect(last['sessionId'], 'session-1');
    expect(last['command'], 'sh /Users/owner/bench17/run.sh');
    expect(last['alsoAsked'], words.consentAlsoAsked(1));
    expect(last['waiting'], words.consentWaiting(1));
    expect((told[0]! as Map).containsKey('alsoAsked'), isFalse);
    expect((told[0]! as Map).containsKey('waiting'), isFalse);

    // Answered, the second session's request takes its place.
    unawaited(runs.settle('session-1', allow: false));
    await settleDisk(tester);
    final next = plaquesTold().last! as Map;
    expect(next['sessionId'], 'session-2');
    expect(
      next['title'],
      words.consentAskNamedIn('saqlume', '~/development/tez/app'),
    );
    expect(next.containsKey('waiting'), isFalse);
  });

  // Final review I2: the panel shows what the plaque shows, invisible
  // characters made visible in the command and in the reason alike.
  testWidgets('the panel is told the command and the reason with nothing '
      'left invisible', (tester) async {
    final runs = await open(tester);
    await ask(
      tester,
      runs,
      argv: const ['sh', '-c', 'echo ok \u202E;rm -rf ~\u202C'],
      reason: 'Safe\u200B check \u2066x\u2069',
    );

    final told = plaquesTold().last! as Map;
    expect(told['command'], r"sh -c 'echo ok \u{202E};rm -rf ~\u{202C}'");
    expect(
      told['reason'],
      words.consentReason(r'Safe\u{200B} check \u{2066}x\u{2069}'),
    );
  });

  testWidgets('the panel speaks the language the window speaks', (
    tester,
  ) async {
    final runs = await open(tester, language: 'ru');
    await ask(tester, runs);

    final russian = lookupAppLocalizations(const Locale('ru'));
    final told = plaquesTold().last! as Map;
    expect(
      told['title'],
      russian.consentAskNamedIn('bench17', '~/development/tez/app'),
    );
    expect(told['allow'], russian.consentAllow);
    expect(told['tooltip'], russian.consentOpenSession);
  });

  testWidgets('«Allow» on the panel allows the session and leaves the setting '
      'alone', (tester) async {
    final runs = await open(tester);
    final run = await ask(tester, runs);

    await hostSays(tester, 'answerConsent', {
      'sessionId': 'session-1',
      'allow': true,
      'remember': false,
    });
    await settleDisk(tester);

    expect(runs.pending, isEmpty);
    expect(spawned, ['sh']);
    expect(runs.describe(run.runId)!.status, isNot(RunStatus.awaitingOwner));
    expect(askedForSettings(), isFalse);
    expect(plaquesTold().last, isNull);
  });

  for (final (allow, policy) in [(true, 'allow'), (false, 'deny')]) {
    testWidgets('with the tick on the panel, the answer writes $policy for '
        'every session', (tester) async {
      final runs = await open(tester);
      final run = await ask(tester, runs);

      await hostSays(tester, 'answerConsent', {
        'sessionId': 'session-1',
        'allow': allow,
        'remember': true,
      });
      await settleDisk(tester);

      expect(runs.pending, isEmpty);
      expect(
        helper.requests
            .lastWhere((request) => request.type == 'change_setting')
            .payload,
        {'key': 'agents.run_commands', 'value': policy},
      );
      expect(
        runs.describe(run.runId)!.status,
        allow ? isNot(RunStatus.awaitingOwner) : RunStatus.denied,
      );
    });
  }

  /// A press on a panel the window had already replaced: the session it
  /// names is not waiting any more, or never was. It answers nothing, and
  /// the session it names is not answered ahead of its asking.
  testWidgets('an answer for a session that is not waiting is dropped', (
    tester,
  ) async {
    final runs = await open(tester);
    await ask(tester, runs);

    await hostSays(tester, 'answerConsent', {
      'sessionId': 'session-2',
      'allow': true,
      'remember': true,
    });
    await settleDisk(tester);

    expect(runs.pending, hasLength(1));
    expect(spawned, isEmpty);
    expect(askedForSettings(), isFalse);

    // Its own request still waits for the owner.
    await ask(tester, runs, session: 'session-2', name: 'saqlume');
    expect(runs.pending, hasLength(2));
    expect(spawned, isEmpty);
  });

  /// Final review M4: the panel's press carries the session it showed. One
  /// that waits but is not the one on the plaque — the panel was showing it
  /// when the window put another in its place — is not answered by it.
  testWidgets('an answer for a session that waits but is not on the plaque '
      'is dropped', (tester) async {
    final runs = await open(tester);
    await ask(tester, runs);
    await ask(tester, runs, session: 'session-2', name: 'saqlume');
    expect((plaquesTold().last! as Map)['sessionId'], 'session-1');

    await hostSays(tester, 'answerConsent', {
      'sessionId': 'session-2',
      'allow': true,
      'remember': false,
    });
    await settleDisk(tester);

    expect(runs.pending, hasLength(2));
    expect(spawned, isEmpty);
  });

  testWidgets('an answer the window cannot read answers nothing', (
    tester,
  ) async {
    final runs = await open(tester);
    await ask(tester, runs);

    await hostSays(tester, 'answerConsent', {'sessionId': 'session-1'});
    await hostSays(tester, 'answerConsent', {
      'sessionId': 'session-1',
      'allow': 'yes',
      'remember': false,
    });
    await settleDisk(tester);

    expect(runs.pending, hasLength(1));
  });

  testWidgets('a press on the panel opens the session as a press on its row', (
    tester,
  ) async {
    final runs = await open(tester);
    await ask(tester, runs);
    List<Object?> raised() => [
      for (final call in native.calls)
        if (call.method == 'activateTerminal') (call.arguments as Map)['tty'],
    ];

    await hostSays(tester, 'openConsentSession', {'sessionId': 'session-1'});
    expect(raised(), ['ttys001']);
    expect(runs.pending, hasLength(1), reason: 'opening it answers nothing');

    // A session the snapshot does not hold opens nothing.
    await hostSays(tester, 'openConsentSession', {'sessionId': 'session-3'});
    await hostSays(tester, 'openConsentSession', {'sessionId': 3});
    expect(raised(), ['ttys001']);
  });

  /// A picture asked for, by an agent's call in the case's own zone, and
  /// what the owner said to it once they do.
  List<CaptureAnswer> askForAPicture(
    WidgetTester tester,
    CaptureCaller caller, {
    CaptureSubject subject = const ScreenSubject(),
  }) {
    final said = <CaptureAnswer>[];
    unawaited(captures.ask(caller, subject).then(said.add));
    return said;
  }

  const bench = CaptureSession(
    id: 'session-1',
    name: 'bench17',
    cwd: '~/development/tez/app',
  );

  testWidgets('a prompt macOS shows reaches the panel with its one button, '
      'which puts it away and opens nothing', (tester) async {
    final prompts = PrivacyPromptBook();
    addTearDown(prompts.dispose);
    final runs = await open(tester, privacyPrompts: prompts);
    await ask(tester, runs);
    List<Object?> raised() => [
      for (final call in native.calls)
        if (call.method == 'activateTerminal') (call.arguments as Map)['tty'],
    ];

    prompts.add(
      const PrivacyPrompt(
        request: '87968.187',
        service: 'kTCCServiceSystemPolicyAppData',
        command: ['rm', '-rf', '~/Library/Containers/x'],
        sessionId: 'session-2',
        sessionName: 'saqlume',
      ),
    );
    await tester.pumpAndSettle();
    expect(plaquesTold().last, {
      'sessionId': 'privacy:87968.187',
      'title': words.privacyPromptTitle(words.privacyPromptAppData),
      'command': 'rm -rf ~/Library/Containers/x',
      'reason': words.privacyPromptSessionNamed('saqlume'),
      'waiting': words.consentWaiting(1),
      'deny': words.privacyPromptGotIt,
      'tooltip': words.consentOpenSession,
      'tooLong': words.consentCommandTooLong,
      'armDelayMs': 700,
    });

    // A press on it opens the session whose command it is.
    await hostSays(tester, 'openConsentSession', {
      'sessionId': 'privacy:87968.187',
    });
    expect(raised(), ['ttys002']);

    await hostSays(tester, 'answerConsent', {
      'sessionId': 'privacy:87968.187',
      'allow': false,
      'remember': false,
    });
    expect(prompts.pending, isEmpty);
    expect(plaquesTold().last, containsPair('sessionId', 'session-1'));
    expect(runs.pending, hasLength(1), reason: 'the run is not answered');
    expect(askedForSettings(), isFalse);
  });

  /// A change of a setting goes to the panel as a request does: its own
  /// buttons, no tick, the owner's delay, and for an edit of the file no
  /// session to open.
  testWidgets('a setting is told to the panel and answered from it', (
    tester,
  ) async {
    await open(tester);
    helper.publish(
      snapshotJson(
        settings: settingsJson(consentArmMilliseconds: 1200),
        settingAsks: [settingAskJson(id: 'f-1', session: null)],
      ),
    );
    await tester.pumpAndSettle();
    expect(plaquesTold().last, {
      'sessionId': 'setting:f-1',
      'title': words.consentSettingFile,
      'command': words.consentSettingMoves(
        words.settingsAgentPolicy,
        'ask for each session',
        'always allow',
      ),
      'reason': words.consentSettingFileReason,
      'alsoAsked': words.consentRunsAllow,
      'deny': words.consentSettingKeep,
      'allow': words.consentSettingChange,
      'tooltip': '',
      'tooLong': words.consentCommandTooLong,
      'armDelayMs': 1200,
    });

    await hostSays(tester, 'answerConsent', {
      'sessionId': 'setting:f-1',
      'allow': false,
      'remember': false,
    });
    await tester.pumpAndSettle();
    expect(
      helper.requests
          .singleWhere((request) => request.type == 'answer_setting_ask')
          .payload,
      {'id': 'f-1', 'change': false},
    );
    expect(plaquesTold().last, isNull);
  });

  testWidgets('runs and captures share one queue, oldest first', (
    tester,
  ) async {
    final runs = await open(tester);
    await ask(tester, runs);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    final picture = askForAPicture(tester, const CaptureOutsider());
    await tester.pumpAndSettle();

    final first = plaquesTold().last! as Map;
    expect(first['sessionId'], 'session-1');
    expect(first['waiting'], words.consentWaiting(1));

    unawaited(runs.settle('session-1', allow: false));
    await settleDisk(tester);

    expect(plaquesTold().last, {
      'sessionId': 'capture:outside',
      'title': words.consentCallerOutside,
      'command': words.consentCaptureScreen,
      'reason': words.consentCaptureReason,
      'remember': words.consentRemember,
      'deny': words.consentDeny,
      'allow': words.consentAllow,
      'tooltip': words.consentOpenSession,
      'tooLong': words.consentCommandTooLong,
      'armDelayMs': 700,
    });
    expect(find.text(words.consentCallerOutside), findsOneWidget);
    expect(picture, isEmpty);
    // Its two minutes would outlive the case.
    captures.settle('outside', allow: false);
    await tester.pumpAndSettle();
  });

  /// The panel's third button: the session takes its next pictures unasked,
  /// and the setting is left as it is.
  testWidgets('«Allow this session» on the panel allows the session\'s next '
      'pictures', (tester) async {
    await open(tester);
    final picture = askForAPicture(tester, bench);
    await tester.pumpAndSettle();
    expect(
      (plaquesTold().last! as Map)['allowSession'],
      words.consentAllowSession,
    );

    await hostSays(tester, 'answerConsent', {
      'sessionId': 'capture:session:session-1',
      'allow': true,
      'remember': false,
      'forSession': true,
    });
    await tester.pumpAndSettle();

    expect(picture, [CaptureAnswer.allowed]);
    final next = askForAPicture(tester, bench);
    await tester.pumpAndSettle();
    expect(next, [CaptureAnswer.allowed]);
    expect(captures.pending, isEmpty);
    expect(askedForSettings(), isFalse);
  });

  testWidgets('an answer by key touches only that ask', (tester) async {
    final runs = await open(tester);
    final picture = askForAPicture(
      tester,
      bench,
      subject: const WindowSubject(id: 42, app: 'Simulator'),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await ask(tester, runs);
    final told = plaquesTold().last! as Map;
    expect(told['sessionId'], 'capture:session:session-1');
    expect(
      told['title'],
      words.consentCaptureAskNamedIn('bench17', '~/development/tez/app'),
    );
    expect(told['command'], words.consentCaptureAppWindow('Simulator'));

    // The run of the same session waits behind the picture: its key is not
    // the one on the plaque.
    await hostSays(tester, 'answerConsent', {
      'sessionId': 'session-1',
      'allow': true,
      'remember': false,
    });
    await settleDisk(tester);
    expect(picture, isEmpty);
    expect(runs.pending, hasLength(1));

    await hostSays(tester, 'answerConsent', {
      'sessionId': 'capture:session:session-1',
      'allow': true,
      'remember': false,
    });
    await settleDisk(tester);

    expect(picture, [CaptureAnswer.allowed]);
    expect(runs.pending, hasLength(1));
    expect(spawned, isEmpty);
    expect(askedForSettings(), isFalse);
    expect((plaquesTold().last! as Map)['sessionId'], 'session-1');
  });

  for (final (allow, policy, answer) in [
    (true, 'allow', CaptureAnswer.allowed),
    (false, 'deny', CaptureAnswer.denied),
  ]) {
    testWidgets('with the tick, a capture answer writes $policy and settles '
        'every picture waiting', (tester) async {
      final runs = await open(tester);
      final first = askForAPicture(tester, bench);
      final second = askForAPicture(tester, const CaptureOutsider());
      await ask(tester, runs, session: 'session-2', name: 'saqlume');

      await hostSays(tester, 'answerConsent', {
        'sessionId': 'capture:session:session-1',
        'allow': allow,
        'remember': true,
      });
      await settleDisk(tester);

      expect(first, [answer]);
      expect(second, [answer]);
      final written = helper.requests
          .lastWhere((request) => request.type == 'change_setting')
          .payload;
      expect(written, {'key': 'agents.take_pictures', 'value': policy});
      expect(
        runs.pending,
        hasLength(1),
        reason: 'runs have a setting of their own',
      );
    });
  }

  testWidgets('a press on a capture plaque opens the session that asks, and '
      'an outsider has none', (tester) async {
    await open(tester);
    askForAPicture(tester, bench);
    await tester.pumpAndSettle();
    List<Object?> raised() => [
      for (final call in native.calls)
        if (call.method == 'activateTerminal') (call.arguments as Map)['tty'],
    ];

    await hostSays(tester, 'openConsentSession', {
      'sessionId': 'capture:session:session-1',
    });
    await hostSays(tester, 'openConsentSession', {
      'sessionId': 'capture:outside',
    });

    expect(raised(), ['ttys001']);
    expect(
      captures.pending,
      hasLength(1),
      reason: 'opening it answers nothing',
    );
    captures.settle(bench.key, allow: false);
    await tester.pumpAndSettle();
  });

  testWidgets('the window\'s plaque answers a capture by its own buttons', (
    tester,
  ) async {
    await open(tester);
    final picture = askForAPicture(tester, const CaptureOutsider());
    await tester.pumpAndSettle();
    expect(find.text(words.consentCaptureScreen), findsOneWidget);
    expect(find.text(words.consentCaptureReason), findsOneWidget);

    // Dead until it has stood for a moment.
    await tester.tap(find.text(words.consentAllow));
    await tester.pumpAndSettle();
    expect(picture, isEmpty);
    await tester.pump(const Duration(milliseconds: 700));
    await tester.tap(find.text(words.consentAllow));
    await tester.pumpAndSettle();

    expect(picture, [CaptureAnswer.allowed]);
    expect(find.text(words.consentCaptureScreen), findsNothing);
  });
}
