import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/agents/desk/capture_book.dart';
import 'package:saqlume/agents/desk/command_line.dart';
import 'package:saqlume/agents/desk/consent.dart';
import 'package:saqlume/agents/desk/privacy_prompt.dart';
import 'package:saqlume/agents/desk/run_book.dart';
import 'package:saqlume/agents/desk/run_journal.dart';
import 'package:saqlume/agents/desk/screen_capture.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/app/formatting.dart' show vendorLabel;
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/job_login.dart';
import 'package:saqlume/console/job_removal.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/setting_ask.dart';
import 'package:saqlume/core/model/settings.dart';
import 'package:saqlume/core/platform/places.dart';
import 'package:saqlume/core/platform/platform_keys.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/launch/launch_login.dart';
import 'package:saqlume/launch/new_session_rules.dart';
import 'package:saqlume/panel/panel_host.dart';
import 'package:saqlume/tracker/tracker_holding.dart';
import 'package:saqlume/window/code_editors.dart';
import 'package:saqlume/window/consent_plaque.dart';
import 'package:saqlume/window/consent_request.dart';
import 'package:saqlume/window/session_decisions.dart';

import '../support/centre_app.dart';
import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/hand_ticker.dart';
import '../support/run_book_disk.dart';
import '../support/snapshot_fixtures.dart';

void main() {
  late FakeHelper helper;
  late FakeNativeHost native;
  late Directory root;
  late List<String> spawned;
  RunBook? book;
  final words = lookupAppLocalizations(const Locale('en'));

  setUp(() {
    helper = FakeHelper();
    native = FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
    root = Directory.systemTemp.createTempSync('saqlume-plaque-');
    addTearDown(() => root.deleteSync(recursive: true));
    spawned = [];
    book = null;
  });

  /// Two sessions of the owner's, each in a terminal of its own.
  Map<String, Object?> twoSessions({
    bool both = true,
    String language = 'system',
  }) => snapshotJson(
    settings: settingsJson(language: language),
    agents: [
      agentSessionJson(id: 'session-1', name: 'bench17', tty: 'ttys001'),
      if (both)
        agentSessionJson(id: 'session-2', name: 'saqlume', tty: 'ttys002'),
    ],
  );

  /// The centre with a run book behind its controller, at [width]: the
  /// centre's own minimum unless a case says otherwise.
  Future<(AppController, RunBook, _RecordingHost)> open(
    WidgetTester tester, {
    double width = 1000,
    double height = 900,
    Map<String, Object?>? snapshot,
    Future<Map<String, String>>? environment,
    CaptureBook? captures,
    PrivacyPromptBook? privacyPrompts,
    bool published = true,
    ValueListenable<bool>? inSight,
  }) async {
    tester.view.physicalSize = Size(width, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late final AppController controller;
    final runs = (await tester.runAsync(
      () async => RunBook(
        journal: await RunJournal.open(Directory('${root.path}/runs')),
        consent: Consent(() => controller.settings.agentRunPolicy),
        // Nothing is ever started: the attempt is what says the owner
        // allowed it.
        spawn:
            (executable, _, {required workingDirectory, required environment}) {
              spawned.add(executable);
              throw ProcessException(executable, const []);
            },
        environment: environment ?? SynchronousFuture(const {}),
      ),
    ))!;
    addTearDown(runs.dispose);
    book = runs;
    controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      ticker: noTicker,
      runs: runs,
      captures: captures,
      privacyPrompts: privacyPrompts,
    );
    addTearDown(controller.dispose);
    final host = _RecordingHost();
    await tester.pumpWidget(
      CentreApp(controller: controller, host: host, windowInSight: inSight),
    );
    await tester.pumpAndSettle();
    if (published) {
      helper.publish(snapshot ?? twoSessions());
      await tester.pumpAndSettle();
    }
    return (controller, runs, host);
  }

  /// Lets the real file system finish what the book started.
  Future<void> settleDisk(WidgetTester tester) =>
      settleRunBook(tester, book, Directory('${root.path}/runs'));

  /// The agent's call, made in the case's own zone and not waited for here:
  /// the journal writes its file one write after another, and a write
  /// waited for outside the zone would wait for one inside it that nothing
  /// pumps. The run is in the book at once.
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

  Finder plaque() => find.byType(ConsentPlaque);

  bool askedForSettings() =>
      helper.requests.any((request) => request.type == 'change_setting');

  Map<String, Object?> settingsPayload() => helper.requests
      .lastWhere((request) => request.type == 'change_setting')
      .payload;

  testWidgets('the plaque names the session, its folder, the command and why', (
    tester,
  ) async {
    final (_, runs, _) = await open(tester);
    expect(plaque(), findsNothing);

    await ask(
      tester,
      runs,
      argv: const ['sh', '/Users/owner/bench17/run.sh', 'two words'],
    );

    expect(plaque(), findsOneWidget);
    expect(
      find.text(words.consentAskNamedIn('bench17', '~/development/tez/app')),
      findsOneWidget,
    );
    expect(
      find.text("sh /Users/owner/bench17/run.sh 'two words'"),
      findsOneWidget,
    );
    expect(
      find.text(
        words.consentReason('A series of measurements on the phone over Wi-Fi'),
      ),
      findsOneWidget,
    );
    expect(find.text(words.consentRemember), findsOneWidget);
    expect(find.text(words.consentDeny), findsOneWidget);
    expect(find.text(words.consentAllow), findsOneWidget);
    // One session asking: nobody else waits.
    expect(find.text(words.consentWaiting(1)), findsNothing);
  });

  /// A session the snapshot has no name or folder for is still named as far
  /// as it can be.
  testWidgets('a session with no name or no folder is said without them', (
    tester,
  ) async {
    final (_, runs, _) = await open(tester);

    await ask(tester, runs, name: null);
    expect(
      find.text(words.consentAskIn('~/development/tez/app')),
      findsOneWidget,
    );
    unawaited(runs.settle('session-1', allow: false));
    await settleDisk(tester);

    await ask(tester, runs, session: 'session-2', name: 'x', folder: null);
    expect(find.text(words.consentAskNamed('x')), findsOneWidget);
    unawaited(runs.settle('session-2', allow: false));
    await settleDisk(tester);
  });

  testWidgets('«Allow» without the tick allows this session and leaves the '
      'setting alone', (tester) async {
    final (_, runs, _) = await open(tester);
    final run = await ask(tester, runs);

    await tester.tap(find.text(words.consentAllow));
    await tester.pumpAndSettle();
    await settleDisk(tester);

    expect(plaque(), findsNothing);
    expect(spawned, ['sh']);
    expect(runs.describe(run.runId)!.status, isNot(RunStatus.awaitingOwner));
    expect(askedForSettings(), isFalse);

    // Remembered for the session, and only for it.
    await ask(tester, runs);
    expect(plaque(), findsNothing);
    await ask(tester, runs, session: 'session-2', name: 'saqlume');
    expect(plaque(), findsOneWidget);
  });

  testWidgets('«Deny» without the tick denies this session and leaves the '
      'setting alone', (tester) async {
    final (_, runs, _) = await open(tester);
    final run = await ask(tester, runs);

    await tester.tap(find.text(words.consentDeny));
    await tester.pumpAndSettle();
    await settleDisk(tester);

    expect(plaque(), findsNothing);
    expect(spawned, isEmpty);
    expect(runs.describe(run.runId)!.status, RunStatus.denied);
    expect(askedForSettings(), isFalse);
  });

  /// Just after the window opens, the owner's login shell may take seconds
  /// to say his PATH, and the allowed run waits for it before its first
  /// write. The plaque and the mark must not wait with it: a second press
  /// meanwhile would answer a session already answered.
  testWidgets('the plaque goes the moment «Allow» is pressed', (tester) async {
    final (_, runs, _) = await open(
      tester,
      environment: Completer<Map<String, String>>().future,
    );
    await ask(tester, runs);
    expect(plaque(), findsOneWidget);

    await tester.tap(find.text(words.consentAllow));
    await tester.pump();

    expect(plaque(), findsNothing);
    expect(runs.pending, isEmpty);
  });

  for (final (button, policy, allowed) in [
    ('allow', 'allow', true),
    ('deny', 'deny', false),
  ]) {
    testWidgets('with the tick, «$button» answers and writes $policy for '
        'every session', (tester) async {
      final (_, runs, _) = await open(tester);
      final run = await ask(tester, runs);

      await tester.tap(find.text(words.consentRemember));
      await tester.pumpAndSettle();
      expect(plaque(), findsOneWidget, reason: 'the tick answers nothing');
      expect(askedForSettings(), isFalse);

      await tester.tap(
        find.text(allowed ? words.consentAllow : words.consentDeny),
      );
      await tester.pumpAndSettle();
      await settleDisk(tester);

      expect(plaque(), findsNothing);
      expect(settingsPayload(), {
        'key': 'agents.run_commands',
        'value': policy,
      });
      expect(
        runs.describe(run.runId)!.status,
        allowed ? isNot(RunStatus.awaitingOwner) : RunStatus.denied,
      );
      expect(spawned, allowed ? ['sh'] : isEmpty);
    });
  }

  testWidgets('a press on the plaque opens the session; one on the tick does '
      'not', (tester) async {
    final (_, runs, host) = await open(tester);
    await ask(tester, runs);

    await tester.tap(find.text(words.consentRemember));
    await tester.pumpAndSettle();
    expect(host.activations, isEmpty);

    await tester.tap(find.byType(Checkbox));
    await tester.pumpAndSettle();
    expect(host.activations, isEmpty);

    await tester.tap(
      find.text(
        words.consentReason(
          'A series of measurements '
          'on the phone over Wi-Fi',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(host.activations, ['ttys001']);

    await tester.tap(
      find.text(words.consentAskNamedIn('bench17', '~/development/tez/app')),
    );
    await tester.pumpAndSettle();
    expect(host.activations, ['ttys001', 'ttys001']);
    expect(plaque(), findsOneWidget, reason: 'opening it answers nothing');

    // The command can be selected, so a press on it selects: it neither
    // opens the session nor answers.
    await tester.tap(find.text('sh /Users/owner/bench17/run.sh'));
    await tester.pumpAndSettle();
    expect(host.activations, ['ttys001', 'ttys001']);
    expect(plaque(), findsOneWidget);
    expect(runs.pending, hasLength(1));
  });

  testWidgets('a press on the plaque of a session the snapshot does not hold '
      'opens nothing', (tester) async {
    final (_, runs, host) = await open(tester);
    await ask(tester, runs, session: 'session-3');

    // Withdrawn on the next snapshot; until then the plaque stands, and a
    // press finds no row to open.
    await tester.tap(find.text("sh /Users/owner/bench17/run.sh"));
    await tester.pumpAndSettle();
    expect(host.activations, isEmpty);
    expect(host.consoles, isEmpty);
  });

  /// Review focus 3: one plaque at a time, with a count of the others.
  testWidgets('two sessions asking make one plaque and «1 more»; the answer '
      'brings the second', (tester) async {
    final (_, runs, _) = await open(tester);
    await ask(tester, runs);
    await ask(
      tester,
      runs,
      session: 'session-2',
      name: 'saqlume',
      folder: '~/development/my/saqlume',
      argv: const ['flutter', 'test'],
    );

    expect(plaque(), findsOneWidget);
    expect(
      find.text(words.consentAskNamedIn('bench17', '~/development/tez/app')),
      findsOneWidget,
    );
    expect(find.text(words.consentWaiting(1)), findsOneWidget);

    await tester.tap(find.text(words.consentDeny));
    await tester.pumpAndSettle();

    expect(plaque(), findsOneWidget);
    expect(
      find.text(words.consentAskNamedIn('saqlume', '~/development/my/saqlume')),
      findsOneWidget,
    );
    expect(find.text('flutter test'), findsOneWidget);
    expect(find.text(words.consentWaiting(1)), findsNothing);
    await settleDisk(tester);
  });

  /// Review focus 3: a session that asks twice is one request; its oldest
  /// command is shown, and the plaque says the answer covers another.
  testWidgets('one session asking twice is one plaque, with its first '
      'command', (tester) async {
    final (_, runs, _) = await open(tester);
    final first = await ask(tester, runs, argv: const ['make', 'first']);
    final second = await ask(tester, runs, argv: const ['make', 'second']);

    expect(plaque(), findsOneWidget);
    expect(find.text('make first'), findsOneWidget);
    expect(find.text('make second'), findsNothing);
    expect(find.text(words.consentWaiting(1)), findsNothing);
    expect(find.text(words.consentAlsoAsked(1)), findsOneWidget);

    await tester.tap(find.text(words.consentDeny));
    await tester.pumpAndSettle();
    await settleDisk(tester);

    expect(plaque(), findsNothing);
    expect(runs.describe(first.runId)!.status, RunStatus.denied);
    expect(runs.describe(second.runId)!.status, RunStatus.denied);
  });

  /// Review focus 2: nobody is left to answer for.
  testWidgets('a session that leaves the snapshot takes its plaque with it', (
    tester,
  ) async {
    final (_, runs, _) = await open(tester);
    final run = await ask(tester, runs);
    expect(plaque(), findsOneWidget);

    helper.publish(snapshotJson(agents: [agentSessionJson(id: 'session-2')]));
    await tester.pumpAndSettle();

    expect(plaque(), findsNothing);
    expect(runs.describe(run.runId)!.status, RunStatus.withdrawn);
    await settleDisk(tester);
  });

  /// No default button: the plaque never holds the keyboard, so neither a
  /// key meant for the console nor Tab walking the window reaches it.
  testWidgets('Tab, Return and Space press nothing on the plaque', (
    tester,
  ) async {
    final (_, runs, _) = await open(tester);
    await ask(tester, runs);
    await tester.tap(find.text(words.consentRemember));
    await tester.pumpAndSettle();

    for (var i = 0; i < 6; i++) {
      for (final key in [
        LogicalKeyboardKey.tab,
        LogicalKeyboardKey.space,
        LogicalKeyboardKey.enter,
        LogicalKeyboardKey.numpadEnter,
      ]) {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }
    }

    expect(plaque(), findsOneWidget);
    expect(runs.pending, hasLength(1));
    expect(spawned, isEmpty);
    expect(askedForSettings(), isFalse);
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused != null) {
      expect(
        find.descendant(of: plaque(), matching: find.byWidget(focused.widget)),
        findsNothing,
      );
    }
  });

  testWidgets('under the pointer the plaque lights up and says it opens the '
      'session', (tester) async {
    final (_, runs, _) = await open(tester);
    await ask(tester, runs);
    Color ground() => tester
        .widget<Material>(
          find.descendant(
            of: plaque(),
            matching: find.byKey(const Key('consent-plaque-ground')),
          ),
        )
        .color!;
    final still = ground();

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(
      tester.getCenter(find.text("sh /Users/owner/bench17/run.sh")),
    );
    await tester.pumpAndSettle();

    expect(ground(), isNot(still));
    expect(find.byTooltip(words.consentOpenSession), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text(words.consentOpenSession), findsOneWidget);
    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();
  });

  /// A request must not hide behind the page the owner happens to have open.
  testWidgets('the plaque stands over every page of the centre', (
    tester,
  ) async {
    final (controller, runs, _) = await open(tester);
    await ask(tester, runs);

    for (final section in DashboardSection.values) {
      controller.openSection(section);
      await tester.pumpAndSettle();
      expect(plaque(), findsOneWidget, reason: section.name);
      final page = tester.getRect(find.byKey(section.key));
      expect(tester.getRect(plaque()).bottom, lessThanOrEqualTo(page.top));
    }
  });

  // Final review M4: the plaque pushes the centre down as it appears, and a
  // click meant for what stood there must not land on an answer.
  testWidgets('a press on a button just after the plaque appears does '
      'nothing; one after the arming delay answers', (tester) async {
    final (_, runs, _) = await open(tester);
    unawaited(
      runs.ask(
        RunAsk(
          sessionId: 'session-1',
          sessionName: 'bench17',
          sessionCwd: '~/development/tez/app',
          argv: const ['sh', 'run.sh'],
          cwd: root.path,
          reason: 'Measure',
        ),
      ),
    );
    await tester.pump();
    expect(plaque(), findsOneWidget);

    final sounds = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        // A button's own click feedback is not the error sound.
        if (call.method == 'SystemSound.play' &&
            call.arguments == 'SystemSoundType.alert') {
          sounds.add(call.arguments);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text(words.consentAllow));
    await tester.tap(find.text(words.consentDeny));
    await tester.pump();
    expect(runs.pending, hasLength(1), reason: 'not armed yet');
    expect(spawned, isEmpty);
    // The owner's choice of 2026-11-03: a press too early says so by the
    // error sound, once for each.
    expect(sounds, ['SystemSoundType.alert', 'SystemSoundType.alert']);

    await tester.pump(defaultConsentArmDelay);
    await tester.tap(find.text(words.consentAllow));
    await tester.pump();
    expect(runs.pending, isEmpty);
    expect(sounds, hasLength(2), reason: 'a press that answers is silent');
    await settleDisk(tester);
    expect(spawned, ['sh']);
  });

  // Final review N7: a plaque that came while the window was out of sight
  // arms once the owner can see it, and a click that brings the window
  // forward does not land on an answer.
  testWidgets('the plaque arms only while the window is in sight', (
    tester,
  ) async {
    final inSight = ValueNotifier(false);
    addTearDown(inSight.dispose);
    final (_, runs, _) = await open(tester, inSight: inSight);
    unawaited(
      runs.ask(
        RunAsk(
          sessionId: 'session-1',
          sessionName: 'bench17',
          sessionCwd: '~/development/tez/app',
          argv: const ['sh', 'run.sh'],
          cwd: root.path,
          reason: 'Measure',
        ),
      ),
    );
    await tester.pump();
    await tester.pump(defaultConsentArmDelay * 3);
    // The click on a covered window lands before the word that it is in
    // sight again.
    await tester.tap(find.text(words.consentAllow));
    await tester.pump();
    expect(runs.pending, hasLength(1), reason: 'armed out of sight');

    inSight.value = true;
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text(words.consentAllow));
    await tester.pump();
    expect(runs.pending, hasLength(1), reason: 'armed while hidden');

    // Armed in sight, then out of it and back: it waits once more.
    await tester.pump(defaultConsentArmDelay);
    inSight.value = false;
    await tester.pump(defaultConsentArmDelay);
    inSight.value = true;
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text(words.consentAllow));
    await tester.pump();
    expect(runs.pending, hasLength(1), reason: 'armed while away');

    await tester.pump(defaultConsentArmDelay);
    await tester.tap(find.text(words.consentAllow));
    await tester.pump();
    expect(runs.pending, isEmpty);
    await settleDisk(tester);
    expect(spawned, ['sh']);
  });

  /// By the owner's word of 2026-10-20: a session that takes many pictures
  /// is allowed them once, until it ends.
  testWidgets('«Allow this session» on a picture allows the session\'s next '
      'ones unasked', (tester) async {
    final captures = CaptureBook();
    addTearDown(captures.dispose);
    await open(tester, captures: captures);
    const bench = CaptureSession(id: 'session-1', name: 'bench17');
    CaptureAnswer? first;
    unawaited(
      captures.ask(bench, const ScreenSubject()).then((said) => first = said),
    );
    await tester.pump();
    await tester.pump(defaultConsentArmDelay);
    await tester.tap(find.text(words.consentAllowSession));
    await tester.pumpAndSettle();

    expect(first, CaptureAnswer.allowed);
    expect(plaque(), findsNothing);
    expect(askedForSettings(), isFalse);
    CaptureAnswer? next;
    unawaited(
      captures.ask(bench, const ScreenSubject()).then((said) => next = said),
    );
    await tester.pumpAndSettle();
    expect(next, CaptureAnswer.allowed);
    expect(plaque(), findsNothing);
  });

  /// Found 2026-10-23: a picture asked two seconds after a restart flashed
  /// the plaque under «always allow», asked under the defaults the window
  /// held before the snapshot told it the owner's.
  group('before the first snapshot', () {
    testWidgets('a picture waits unasked, and «always allow» takes it', (
      tester,
    ) async {
      final captures = CaptureBook();
      addTearDown(captures.dispose);
      await open(tester, captures: captures, published: false);
      const bench = CaptureSession(id: 'session-1', name: 'bench17');
      CaptureAnswer? said;
      unawaited(
        captures
            .ask(bench, const ScreenSubject())
            .then((answer) => said = answer),
      );
      await tester.pump();
      await tester.pump(defaultConsentArmDelay);

      expect(plaque(), findsNothing);
      expect(said, isNull, reason: 'it waits for the snapshot');

      helper.publish(
        snapshotJson(
          settings: settingsJson(agentCapturePolicy: 'allow'),
          agents: [
            agentSessionJson(id: 'session-1', name: 'bench17', tty: 'ttys001'),
          ],
        ),
      );
      await tester.pump();
      expect(plaque(), findsNothing);
      await tester.pumpAndSettle();

      expect(said, CaptureAnswer.allowed);
      expect(plaque(), findsNothing);
    });

    testWidgets('a run waits unasked, and under «ask» the plaque comes up '
        'with the snapshot', (tester) async {
      final (_, runs, _) = await open(tester, published: false);
      await ask(tester, runs);

      expect(plaque(), findsNothing);

      helper.publish(twoSessions());
      await tester.pumpAndSettle();

      expect(plaque(), findsOneWidget);
      expect(spawned, isEmpty);
    });
  });

  group('without the right to record the screen', () {
    Future<CaptureBook> told(WidgetTester tester) async {
      final captures = CaptureBook();
      addTearDown(captures.dispose);
      native.reply('askForScreenRecording', null);
      await open(tester, captures: captures);
      captures.tellRecordingMissing(
        const CaptureSession(id: 'session-1', name: 'bench17'),
        const ScreenSubject(),
      );
      await tester.pump();
      await tester.pump(defaultConsentArmDelay);
      return captures;
    }

    bool askedMacOS() =>
        native.calls.any((call) => call.method == 'askForScreenRecording');

    testWidgets('the plaque says so, with no tick and nothing to allow', (
      tester,
    ) async {
      final captures = await told(tester);

      expect(find.text(words.consentCaptureNoRecording), findsOneWidget);
      expect(find.byType(Checkbox), findsNothing);
      expect(find.text(words.consentAllow), findsNothing);
      expect(find.text(words.consentAllowSession), findsNothing);
      expect(find.text(words.consentClose), findsOneWidget);
      expect(find.text(words.consentOpenSettings), findsOneWidget);
      captures.settle('session:session-1', allow: false);
    });

    testWidgets('«Open Settings» asks macOS, and the plaque goes', (
      tester,
    ) async {
      final captures = await told(tester);

      await tester.tap(find.text(words.consentOpenSettings));
      await tester.pumpAndSettle();

      expect(askedMacOS(), isTrue);
      expect(captures.pending, isEmpty);
      expect(plaque(), findsNothing);
      expect(askedForSettings(), isFalse);
    });

    testWidgets('«Close» only closes', (tester) async {
      final captures = await told(tester);

      await tester.tap(find.text(words.consentClose));
      await tester.pumpAndSettle();

      expect(askedMacOS(), isFalse);
      expect(captures.pending, isEmpty);
      expect(plaque(), findsNothing);
    });
  });

  testWidgets('a run\'s plaque offers no «Allow this session»', (tester) async {
    final (_, runs, _) = await open(tester);
    await ask(tester, runs);
    expect(plaque(), findsOneWidget);
    expect(find.text(words.consentAllowSession), findsNothing);
  });

  for (final language in ['en', 'ru']) {
    testWidgets('a picture\'s three buttons fit the narrowest centre in '
        '$language', (tester) async {
      final captures = CaptureBook();
      addTearDown(captures.dispose);
      await open(
        tester,
        width: 480.0,
        height: AppWindowMinimum.height,
        snapshot: twoSessions(language: language),
        captures: captures,
      );
      unawaited(
        captures.ask(
          CaptureSession(
            id: 'session-1',
            name: List.filled(12, 'bench').join('-'),
            cwd: '~/${List.filled(20, 'folder').join('/')}',
          ),
          const ScreenSubject(),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final said = lookupAppLocalizations(Locale(language));
      for (final button in [
        said.consentDeny,
        said.consentAllow,
        said.consentAllowSession,
      ]) {
        final at = tester.getRect(find.text(button));
        expect(at.right, lessThanOrEqualTo(480.0));
      }
      // The ask's two minutes must not outlive the test.
      captures.settle('session:session-1', allow: false);
    });
  }

  /// In both languages: the Russian words are the longer ones.
  for (final language in ['en', 'ru']) {
    testWidgets('long words fit the narrowest centre in $language', (
      tester,
    ) async {
      final (_, runs, _) = await open(
        tester,
        width: 480.0,
        // The window at its smallest: the long command's box gives up
        // lines to the page beneath.
        height: AppWindowMinimum.height,
        snapshot: twoSessions(language: language),
      );
      final long = List.filled(40, 'measurement').join(' ');
      await ask(
        tester,
        runs,
        name: List.filled(12, 'bench').join('-'),
        folder: '~/${List.filled(20, 'folder').join('/')}',
        argv: [
          'sh',
          '/Users/owner/${'x' * 400}/run.sh',
          for (var i = 0; i < 40; i++) '--flag-$i',
        ],
        reason: long,
      );
      await ask(tester, runs, session: 'session-2', name: 'saqlume');

      expect(tester.takeException(), isNull);
      expect(plaque(), findsOneWidget);
      // The plaque speaks the language asked for.
      expect(
        find.text(lookupAppLocalizations(Locale(language)).consentRemember),
        findsOneWidget,
      );
      expect(tester.getSize(plaque()).width, lessThanOrEqualTo(480.0));
      // The page keeps most of the height the window has at its smallest.
      expect(
        tester.getSize(plaque()).height,
        lessThan(AppWindowMinimum.height / 2),
      );
    });
  }

  // Final review I2: the part of a command that matters can be its end.
  testWidgets('a long command is there to its last word: no ellipsis, '
      'selectable, scrolling inside six lines', (tester) async {
    final (_, runs, _) = await open(tester);
    final script = '${'echo harmless; ' * 80}rm -rf ~/the-part-that-matters';
    await ask(tester, runs, argv: ['/bin/sh', '-c', script]);

    final command = find.text("/bin/sh -c '$script'");
    expect(command, findsOneWidget);
    final text = tester.widget<Text>(command);
    expect(text.maxLines, isNull);
    expect(text.overflow, isNot(TextOverflow.ellipsis));
    expect(
      find.ancestor(of: command, matching: find.byType(SelectionArea)),
      findsOneWidget,
    );
    final box = find.byKey(const Key('consent-plaque-command'));
    final lineHeight = tester.getSize(find.text(words.consentDeny)).height;
    expect(tester.getSize(box).height, lessThan(lineHeight * 8));
    expect(
      tester.getSize(command).height,
      greaterThan(tester.getSize(box).height),
    );

    // The end of it scrolls into sight.
    await tester.drag(box, const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(
      tester.getBottomLeft(command).dy,
      moreOrLessEquals(tester.getBottomLeft(box).dy, epsilon: 1),
    );
  });

  // On the Mac a scroll view does not take the window's primary controller,
  // so a scrollbar left to find one drags a controller nothing scrolls. The
  // plaque stands alone, in a Mac theme of its own: the window's theme is
  // made once per file, for the platform of whichever case made it first.
  testWidgets(
    'the scrollbar of a long command is dragged with the mouse on the Mac',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final script = '${'echo harmless; ' * 80}rm -rf ~/the-part-that-matters';
      final run = RunRecord(
        runId: 'run-1',
        sessionId: 'session-1',
        sessionName: 'bench17',
        sessionCwd: '~/development/tez/app',
        cwd: '/tmp',
        argv: ['/bin/sh', '-c', script],
        reason: 'check',
        status: RunStatus.awaitingOwner,
        outputPath: '/tmp/run-1.log',
        askedAt: DateTime.utc(2026, 10, 21, 9),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.macOS),
          locale: const Locale('en'),
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: ConsentPlaque(
              lines: ConsentLines.of(words, ask: run, waiting: 0, alsoAsked: 0),
              requestKey: run.runId,
              onAnswer: (_, _, {forSession = false}) {},
              onOpen: () {},
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      final command = find.text("/bin/sh -c '$script'");
      final box = find.byKey(const Key('consent-plaque-command'));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      // The thumb shows under a mouse over the scrollbar's track.
      final thumb = tester.getTopRight(box) + const Offset(-3, 6);
      await mouse.addPointer(location: tester.getCenter(box));
      await mouse.moveTo(thumb);
      await tester.pumpAndSettle();
      await mouse.down(thumb);
      await tester.pump();
      await mouse.moveTo(thumb + const Offset(0, 2000));
      await tester.pump();
      await mouse.up();
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      // A mouse drags no text on the Mac: what scrolled it is the thumb.
      expect(
        tester.getBottomLeft(command).dy,
        moreOrLessEquals(tester.getBottomLeft(box).dy, epsilon: 1),
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  // The owner's check of 2026-11-04: the command lit up under the mouse, and
  // ⌘C copied nothing. The keyboard stayed with the console beside it.
  testWidgets(
    '⌘C copies the command selected on the plaque, and the keys still answer '
    'nothing',
    (tester) async {
      final run = RunRecord(
        runId: 'run-1',
        sessionId: 'session-1',
        sessionName: 'bench17',
        sessionCwd: '~/development/tez/app',
        cwd: '/tmp',
        argv: const ['sh', 'run.sh'],
        reason: 'check',
        status: RunStatus.awaitingOwner,
        outputPath: '/tmp/run-1.log',
        askedAt: DateTime.utc(2026, 11, 4, 6),
      );
      final answers = <bool>[];
      final shown = ValueNotifier(true);
      addTearDown(shown.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.macOS),
          locale: const Locale('en'),
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Column(
              children: [
                // The console the owner types in.
                const TextField(key: Key('console'), autofocus: true),
                ValueListenableBuilder(
                  valueListenable: shown,
                  builder: (context, shown, _) => shown
                      ? ConsentPlaque(
                          lines: ConsentLines.of(
                            words,
                            ask: run,
                            waiting: 0,
                            alsoAsked: 0,
                          ),
                          requestKey: run.runId,
                          onAnswer: (allow, _, {forSession = false}) {
                            answers.add(allow);
                          },
                          onOpen: () {},
                        )
                      : const SizedBox(),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // Armed, so a key that reached a button would answer.
      await tester.pump(defaultConsentArmDelay);

      final copied = <String?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String?);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      final command = find.descendant(
        of: find.byKey(const Key('consent-plaque-command')),
        matching: find.byType(Text),
      );
      final said = tester.widget<Text>(command).data!;
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      final start = tester.getTopLeft(command) + const Offset(1, 4);
      await mouse.addPointer(location: start);
      await mouse.down(start);
      await tester.pump();
      await mouse.moveTo(tester.getTopRight(command) + const Offset(-1, 4));
      await tester.pump();
      await mouse.up();
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();

      expect(copied, [said]);

      for (final key in [
        LogicalKeyboardKey.tab,
        LogicalKeyboardKey.space,
        LogicalKeyboardKey.enter,
        LogicalKeyboardKey.numpadEnter,
      ]) {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }
      expect(answers, isEmpty);

      // Answered, the plaque goes, and the keyboard is the console's again.
      shown.value = false;
      await tester.pumpAndSettle();
      final console = tester.state<EditableTextState>(
        find.descendant(
          of: find.byKey(const Key('console')),
          matching: find.byType(EditableText),
        ),
      );
      expect(console.widget.focusNode.hasPrimaryFocus, isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('a short command stands whole with nothing to scroll', (
    tester,
  ) async {
    final (_, runs, _) = await open(tester);
    await ask(tester, runs);

    final command = find.text('sh /Users/owner/bench17/run.sh');
    final box = find.byKey(const Key('consent-plaque-command'));
    expect(tester.getSize(box).height, tester.getSize(command).height);
  });

  group('a capture', () {
    final at = DateTime.utc(2026, 10, 20, 9);
    ConsentRequest capture(
      CaptureCaller caller, {
      CaptureSubject subject = const ScreenSubject(),
    }) => ConsentRequest.of(
      captures: [CaptureAsk(caller: caller, subject: subject, askedAt: at)],
    )!;

    test('names the session, its folder and what is pictured', () {
      const bench = CaptureSession(
        id: 'session-1',
        name: 'bench17',
        cwd: '~/development/tez/app',
      );
      final screen = capture(bench).lines(words);
      expect(
        screen.title,
        words.consentCaptureAskNamedIn('bench17', '~/development/tez/app'),
      );
      expect(screen.command, words.consentCaptureScreen);
      expect(screen.reason, words.consentCaptureReason);
      expect(screen.note, isNull);
      expect(
        capture(const CaptureSession(id: 's', cwd: '~/x')).lines(words).title,
        words.consentCaptureAskIn('~/x'),
      );
      expect(
        capture(const CaptureSession(id: 's')).lines(words).title,
        words.consentCaptureAsk,
      );
    });

    test('names the window the picture will be of', () {
      const bench = CaptureSession(id: 'session-1', name: 'bench17');
      expect(
        capture(
          bench,
          subject: const WindowSubject(
            id: 42,
            app: 'Simulator',
            title: 'iPhone 16',
          ),
        ).lines(words).command,
        words.consentCaptureAppWindowTitled('Simulator', 'iPhone 16'),
      );
      expect(
        capture(
          bench,
          subject: const WindowSubject(id: 7, app: 'Finder'),
        ).lines(words).command,
        words.consentCaptureAppWindow('Finder'),
      );
    });

    // Final review N5: what names the asker and the window is drawn as
    // the command is, with nothing in it the owner could not see.
    test('names the session and the window with nothing hidden', () {
      const session = CaptureSession(
        id: 's',
        name: 'bench\u202E71',
        cwd: '~/x\u2028y',
      );
      final lines = capture(
        session,
        subject: const WindowSubject(
          id: 1,
          app: 'Sim\u200Bulator',
          title: 'iPhone\u3164',
        ),
      ).lines(words);
      expect(
        lines.title,
        words.consentCaptureAskNamedIn(r'bench\u{202E}71', r'~/x\u{2028}y'),
      );
      expect(
        lines.command,
        words.consentCaptureAppWindowTitled(
          r'Sim\u{200B}ulator',
          r'iPhone\u{3164}',
        ),
      );
    });

    test('of a program outside every session says so', () {
      final request = capture(const CaptureOutsider());
      expect(request.lines(words).title, words.consentCallerOutside);
      expect(request.sessionId, isNull);
    });

    test('of a session offers to allow the session; of a program outside '
        'sessions, not', () {
      const bench = CaptureSession(id: 'session-1', name: 'bench17');
      expect(
        capture(bench).lines(words).allowSession,
        words.consentAllowSession,
      );
      expect(
        capture(bench).panelText(words).toWire()['allowSession'],
        words.consentAllowSession,
      );
      expect(
        capture(const CaptureOutsider()).lines(words).allowSession,
        isNull,
      );
      expect(
        capture(const CaptureOutsider())
            .panelText(words)
            .toWire()
            .containsKey('allowSession'),
        isFalse,
      );
    });

    test('without the right to record says so and leads to Settings', () {
      const bench = CaptureSession(id: 'session-1', name: 'bench17');
      final request = ConsentRequest.of(
        captures: [
          CaptureAsk(
            caller: bench,
            subject: const SoughtWindow(app: 'Simulator', title: 'iPhone 16'),
            askedAt: at,
            recordingMissing: true,
          ),
        ],
      )!;
      final lines = request.lines(words);
      expect(lines.title, words.consentCaptureAskNamed('bench17'));
      expect(
        lines.command,
        words.consentCaptureAppWindowTitled('Simulator', 'iPhone 16'),
      );
      expect(lines.reason, words.consentCaptureNoRecording);
      expect(lines.remembers, isFalse);
      // Nothing to allow, for this session or for all.
      expect(lines.allowSession, isNull);
      final corner = request.panelText(words).toWire();
      expect(corner.containsKey('remember'), isFalse);
      expect(corner.containsKey('allowSession'), isFalse);
      expect(corner['deny'], words.consentClose);
      expect(corner['allow'], words.consentOpenSettings);
      expect(
        capture(bench).panelText(words).toWire()['remember'],
        words.consentRemember,
      );
    });

    test('in the corner is the plaque\'s words under its own key', () {
      const bench = CaptureSession(id: 'session-1', name: 'bench17');
      final corner = capture(bench).panelText(words).toWire();
      expect(corner['sessionId'], 'capture:session:session-1');
      expect(corner['title'], words.consentCaptureAskNamed('bench17'));
      // What is pictured stands where a command would: a line that always
      // fits, so «Allow» is never held back for its length.
      expect(corner['command'], words.consentCaptureScreen);
      expect(corner['reason'], words.consentCaptureReason);
      expect(corner.containsKey('alsoAsked'), isFalse);
    });
  });

  group('a change of a setting', () {
    final russian = lookupAppLocalizations(const Locale('ru'));
    ConsentRequest asking(Map<String, Object?> json) =>
        ConsentRequest.of(settings: [SettingAsk.tryFromJson(json)!])!;
    Map<String, Object?> waiting(
      List<Object?> asks, {
      String language = 'system',
    }) => snapshotJson(
      settings: settingsJson(language: language),
      agents: [
        agentSessionJson(id: 'session-1', name: 'bench17', tty: 'ttys001'),
      ],
      settingAsks: asks,
    );
    List<Map<String, Object?>> answers() => [
      for (final request in helper.requests)
        if (request.type == 'answer_setting_ask') request.payload,
    ];

    test('says what is, what will be and what it leads to', () {
      final lines = asking(settingAskJson()).lines(russian);
      expect(
        lines.title,
        'Сессия «bench17» (~/development/tez/app) просит изменить настройку:',
      );
      expect(
        lines.command,
        'Команды агентов\nсейчас: спрашивать для каждой сессии\n'
        'будет: всегда разрешать',
      );
      expect(lines.reason, '«Builds wait for a press each time»');
      expect(lines.note, russian.consentRunsAllow);
      expect((lines.deny, lines.allow), ('Не менять', 'Изменить'));
      expect(lines.remembers, isFalse);

      final file = asking(settingAskJson(session: null)).lines(russian);
      expect(file.title, russian.consentSettingFile);
      expect(file.reason, russian.consentSettingFileReason);

      final delay = asking(
        settingAskJson(key: 'consent.arm_delay', now: 700, asked: 1250),
      ).lines(russian);
      expect(
        delay.command,
        'Задержка кнопок на плашках\nсейчас: 0.7 с\nбудет: 1.25 с',
      );
      final watch = asking(
        settingAskJson(key: 'agents.watch', now: true, asked: false),
      ).lines(russian);
      expect(watch.command, 'Наблюдение\nсейчас: включено\nбудет: выключено');
      expect(watch.note, russian.consentMonitoringLost);
    });

    test('leads to what the value does, on Linux to what it does there', () {
      String? leads(String key, String now, String asked) =>
          asking(settingAskJson(key: key, now: now, asked: asked))
              .lines(words)
              .note;
      const runs = 'agents.run_commands';
      const pictures = 'agents.take_pictures';
      expect(leads(runs, 'allow', 'deny'), words.consentRunsDeny);
      expect(leads(runs, 'allow', 'ask'), words.consentRunsAsk);
      expect(leads(pictures, 'ask', 'allow'), words.consentPicturesAllow);
      expect(leads(pictures, 'ask', 'deny'), words.consentPicturesDeny);
      expect(leads(pictures, 'deny', 'ask'), words.consentPicturesAsk);
      expect(leads(pictures, 'allow', 'ask'), words.consentPicturesAskAgain);
      for (final asked in ['itself', 'word', 'order']) {
        expect(
          leads('agents.defer_tasks', 'word', asked),
          words.consentDefer(asked),
        );
      }

      debugKeysSystem = PlacesSystem.linux;
      addTearDown(() => debugKeysSystem = null);
      expect(leads(runs, 'ask', 'allow'), words.consentRunsLinux);
      expect(leads(pictures, 'ask', 'allow'), words.consentPicturesAllowLinux);
    });

    test('shows the names and the reason with nothing hidden', () {
      final lines = asking(
        settingAskJson(
          name: 'be\u202Ench',
          folder: '~/x\u200B',
          why: 'a\u2066b',
        ),
      ).lines(words);
      expect(
        lines.title,
        words.consentSettingAskNamedIn(r'be\u{202E}nch', r'~/x\u{200B}'),
      );
      expect(lines.reason, words.consentReason(r'a\u{2066}b'));
    });

    test('this build cannot say is no request', () {
      for (final unknown in [
        settingAskJson(key: 'agents.fly'),
        settingAskJson(asked: 'sometimes'),
        settingAskJson(key: 'agents.defer_tasks', now: 'ask', asked: 'word'),
        settingAskJson(key: 'agents.watch', now: 'on', asked: false),
        settingAskJson()..remove('at'),
        settingAskJson()..['by'] = 'the moon',
        {...settingAskJson(session: null), 'by': 'session'},
      ]) {
        expect(SettingAsk.tryFromJson(unknown), isNull, reason: '$unknown');
      }
    });

    test('waits in one line with the others, the oldest first', () {
      final at = DateTime.utc(2026, 8, 19, 23, 58);
      final picture = CaptureAsk(
        caller: const CaptureOutsider(),
        subject: const ScreenSubject(),
        askedAt: at,
      );
      final late = SettingAsk.tryFromJson(settingAskJson())!;
      final early = SettingAsk.tryFromJson(
        settingAskJson(id: 'f-1', session: null, at: '2026-08-19T23:57:00Z'),
      )!;
      final first = ConsentRequest.of(
        captures: [picture],
        settings: [late],
        moreSettings: 2,
      )!;
      expect(first.kind, ConsentKind.capture);
      expect(first.waiting, 3);
      final second = ConsentRequest.of(
        captures: [picture],
        settings: [early, late],
      )!;
      expect(second.key, 'setting:f-1');
      expect(second.waiting, 2);
    });

    testWidgets('stays until the press, which the helper hears; the plaque '
        'goes at once', (tester) async {
      helper.hold('answer_setting_ask');
      await open(tester, snapshot: waiting([settingAskJson()]));
      expect(plaque(), findsOneWidget);
      expect(find.byType(Checkbox), findsNothing);

      await tester.pump(defaultConsentArmDelay);
      await tester.tap(find.text(words.consentSettingChange));
      await tester.pump();
      expect(plaque(), findsNothing);
      expect(answers(), [
        {'id': 's0a-1', 'change': true},
      ]);
      expect(askedForSettings(), isFalse, reason: 'the helper changes it');

      // A snapshot made before the answer still has it.
      helper.publish(waiting([settingAskJson()]));
      await tester.pumpAndSettle();
      expect(plaque(), findsNothing);
      helper.letGo('answer_setting_ask');
      await tester.pumpAndSettle();
      expect(plaque(), findsNothing);

      // The same line written again is asked about again.
      helper.publish(waiting([settingAskJson()]));
      await tester.pumpAndSettle();
      expect(plaque(), findsOneWidget);
    });

    testWidgets('comes back when the helper refuses the answer', (
      tester,
    ) async {
      helper.refuse(
        'answer_setting_ask',
        code: 'setting_ask_gone',
        message: '',
      );
      final (controller, _, _) = await open(
        tester,
        snapshot: waiting([settingAskJson()]),
      );
      await tester.pump(defaultConsentArmDelay);
      await tester.tap(find.text(words.consentSettingKeep));
      await tester.pumpAndSettle();
      expect(answers(), [
        {'id': 's0a-1', 'change': false},
      ]);
      expect(plaque(), findsOneWidget);
      expect(controller.operationError, words.failureSettingAskGone);
    });

    testWidgets('waits anew when the setting moved under it', (tester) async {
      await open(tester, snapshot: waiting([settingAskJson(asked: 'deny')]));
      await tester.pump(defaultConsentArmDelay);
      helper.publish(waiting([settingAskJson(now: 'allow', asked: 'deny')]));
      await tester.pump();
      await tester.pump();
      expect(
        find.textContaining(words.settingsAgentPolicyAllow.toLowerCase()),
        findsOneWidget,
      );
      await tester.tap(find.text(words.consentSettingChange));
      await tester.pump();
      expect(answers(), isEmpty, reason: 'the plaque says something else now');
      await tester.pump(defaultConsentArmDelay);
      await tester.tap(find.text(words.consentSettingChange));
      await tester.pump();
      expect(answers(), hasLength(1));
    });

    testWidgets('the buttons wait as long as the owner set', (tester) async {
      await open(
        tester,
        snapshot: snapshotJson(
          settings: settingsJson(consentArmMilliseconds: 3000),
          settingAsks: [settingAskJson()],
        ),
      );
      await tester.pump(const Duration(milliseconds: 1500));
      await tester.tap(find.text(words.consentSettingChange));
      await tester.pump();
      expect(answers(), isEmpty);
      await tester.pump(const Duration(milliseconds: 1500));
      await tester.tap(find.text(words.consentSettingChange));
      await tester.pump();
      expect(answers(), hasLength(1));
    });

    testWidgets('a press on it opens the session; an edit of the file has '
        'none', (tester) async {
      final (_, _, host) = await open(
        tester,
        snapshot: waiting([settingAskJson()]),
      );
      await tester.tap(find.text(words.consentRunsAllow));
      await tester.pumpAndSettle();
      expect(host.activations, ['ttys001']);
      expect(find.byTooltip(words.consentOpenSession), findsOneWidget);

      helper.publish(waiting([settingAskJson(id: 'f-1', session: null)]));
      await tester.pumpAndSettle();
      await tester.tap(find.text(words.consentRunsAllow));
      await tester.pumpAndSettle();
      expect(host.activations, ['ttys001']);
      expect(find.byTooltip(words.consentOpenSession), findsNothing);
      expect(plaque(), findsOneWidget);
    });

    testWidgets('fits the narrowest centre in Russian', (tester) async {
      await open(
        tester,
        width: 460,
        snapshot: waiting([
          settingAskJson(
            key: 'agents.watch',
            now: true,
            asked: false,
            name: 'перенос зашитых значений в настройки',
            why: 'Ты попросил выключить наблюдение на время записи экрана',
          ),
        ], language: 'ru'),
      );
      expect(tester.takeException(), isNull);
      // The line that says what the press leads to is never cut.
      final note = tester.widget<Text>(
        find.text(russian.consentMonitoringLost),
      );
      expect(note.maxLines, isNull);
      expect(find.text(russian.consentSettingChange), findsOneWidget);
    });
  });

  group('a prompt macOS shows in Saqlume\'s name', () {
    /// A prompt macOS shows in Saqlume's name about an `rm` of [session].
    PrivacyPrompt prompt({
      String request = '87968.187',
      String? session = 'session-1',
      String? name = 'bench17',
      String? folder = '~/development/tez/app',
      AgentVendor? vendor = AgentVendor.claude,
    }) => PrivacyPrompt(
      request: request,
      service: 'kTCCServiceSystemPolicyAppData',
      command: const ['rm', '-rf', '~/Library/Containers/x'],
      program: '/bin/rm',
      sessionId: session,
      sessionName: session == null ? null : name,
      sessionCwd: session == null ? null : folder,
      vendor: session == null ? null : vendor,
    );

    test('says what macOS asks for, the command and whose it is', () {
      String said(PrivacyPrompt prompt) =>
          ConsentRequest.of(privacy: [prompt])!.lines(words).reason;
      final lines = ConsentRequest.of(privacy: [prompt()])!.lines(words);

      expect(lines.title, words.privacyPromptTitle(words.privacyPromptAppData));
      expect(lines.command, 'rm -rf ~/Library/Containers/x');
      expect(
        lines.reason,
        words.privacyPromptSessionNamedIn('bench17', '~/development/tez/app'),
      );
      expect(lines.deny, words.privacyPromptGotIt);
      expect(lines.allowSession, isNull);
      expect(lines.note, isNull);
      expect(lines.allow, isNull);

      expect(
        said(prompt(name: null)),
        words.privacyPromptSessionIn('~/development/tez/app'),
      );
      expect(
        said(prompt(folder: null)),
        words.privacyPromptSessionNamed('bench17'),
      );
      expect(
        said(prompt(name: null, folder: null)),
        words.privacyPromptSessionOf(vendorLabel(words, AgentVendor.claude)),
      );
      expect(
        said(prompt(name: null, folder: null, vendor: null)),
        words.privacyPromptSession,
      );
      expect(said(prompt(session: null)), words.privacyPromptNoSession);
      expect(
        said(prompt(name: 'bench\u202E71')),
        words.privacyPromptSessionNamedIn(
          r'bench\u{202E}71',
          '~/development/tez/app',
        ),
      );
    });

    test('comes before every request, which waits behind it', () {
      final asked = DateTime.utc(2026, 10, 21, 9);
      final request = ConsentRequest.of(
        privacy: [
          prompt(),
          prompt(request: '2.2'),
        ],
        runs: [
          RunRecord(
            runId: 'run-1',
            sessionId: 'session-2',
            sessionName: 'saqlume',
            sessionCwd: null,
            cwd: '/tmp',
            argv: const ['true'],
            reason: 'check',
            status: RunStatus.awaitingOwner,
            outputPath: '/tmp/run-1.log',
            askedAt: asked,
          ),
        ],
        captures: [
          CaptureAsk(
            caller: const CaptureOutsider(),
            subject: const ScreenSubject(),
            askedAt: asked,
          ),
        ],
      )!;

      expect(request.kind, ConsentKind.privacy);
      expect(request.key, 'privacy:87968.187');
      expect(request.sessionId, 'session-1');
      expect(request.lines(words).waiting, words.consentWaiting(3));
    });

    test('in the corner has its one button where «Deny» is, and no «Allow» '
        'or tick', () {
      final corner = ConsentRequest.of(privacy: [prompt()])!
          .panelText(words)
          .toWire();

      expect(corner['sessionId'], 'privacy:87968.187');
      expect(corner['deny'], words.privacyPromptGotIt);
      expect(corner.containsKey('allow'), isFalse);
      expect(corner.containsKey('remember'), isFalse);
      expect(corner.containsKey('allowSession'), isFalse);
      expect(corner['command'], 'rm -rf ~/Library/Containers/x');
    });

    testWidgets('stands before a run\'s plaque until «Got it» puts it away, '
        'answering nothing', (tester) async {
      final prompts = PrivacyPromptBook();
      final (_, runs, _) = await open(tester, privacyPrompts: prompts);
      await ask(tester, runs);

      prompts.add(prompt());
      await tester.pump();
      expect(
        find.text(words.privacyPromptTitle(words.privacyPromptAppData)),
        findsOneWidget,
      );
      expect(find.text('rm -rf ~/Library/Containers/x'), findsOneWidget);
      expect(find.text(words.privacyPromptGotIt), findsOneWidget);
      expect(find.text(words.consentAllow), findsNothing);
      expect(find.text(words.consentDeny), findsNothing);
      expect(find.byType(Checkbox), findsNothing);
      expect(find.text(words.consentWaiting(1)), findsOneWidget);

      await tester.pump(defaultConsentArmDelay);
      await tester.tap(find.text(words.privacyPromptGotIt));
      await tester.pumpAndSettle();

      expect(prompts.pending, isEmpty);
      expect(find.text(words.consentAllow), findsOneWidget);
      expect(runs.pending, hasLength(1), reason: 'the run is not answered');
      expect(spawned, isEmpty);
      expect(askedForSettings(), isFalse);
    });

    testWidgets('goes when macOS\'s prompt does; a press on it opens the '
        'session whose command made macOS ask', (tester) async {
      final prompts = PrivacyPromptBook();
      final (_, _, host) = await open(tester, privacyPrompts: prompts);

      prompts.add(prompt());
      await tester.pump();
      await tester.tap(
        find.text(
          words.privacyPromptSessionNamedIn('bench17', '~/development/tez/app'),
        ),
      );
      await tester.pumpAndSettle();
      expect(host.activations, ['ttys001']);
      expect(
        prompts.pending,
        hasLength(1),
        reason: 'opening it closes nothing',
      );

      // A command in no session has none to open.
      prompts
        ..add(prompt(request: '2.2', session: null))
        ..remove('87968.187');
      await tester.pumpAndSettle();
      await tester.tap(find.text(words.privacyPromptNoSession));
      await tester.pumpAndSettle();
      expect(host.activations, ['ttys001']);

      prompts.remove('2.2');
      await tester.pumpAndSettle();
      expect(plaque(), findsNothing);
    });
  });

  // Final review N5: the session asking for a run is named with nothing in
  // its name or folder the owner could not see.
  test('a run names its session with nothing hidden', () {
    final request = ConsentRequest.of(
      runs: [
        RunRecord(
          runId: 'run-1',
          sessionId: 'session-1',
          sessionName: 'bench\u202E71',
          sessionCwd: '~/x\u2028y',
          cwd: '/tmp',
          argv: const ['true'],
          reason: 'check',
          status: RunStatus.awaitingOwner,
          outputPath: '/tmp/run-1.log',
          askedAt: DateTime.utc(2026, 10, 21, 9),
        ),
      ],
    )!;
    expect(
      request.lines(words).title,
      words.consentAskNamedIn(r'bench\u{202E}71', r'~/x\u{2028}y'),
    );
  });

  group('commandLine', () {
    test('plain words stand bare, the rest in single quotes', () {
      expect(
        commandLine(const ['flutter', 'test', 'test/window']),
        'flutter test test/window',
      );
      expect(
        commandLine(const ['sh', '-c', r'echo $HOME', '', "it's", '~/x']),
        "sh -c 'echo \$HOME' '' 'it'\\''s' '~/x'",
      );
      expect(
        commandLine(const ['--key=a,b:c@d%e+f', '/usr/bin/env']),
        '--key=a,b:c@d%e+f /usr/bin/env',
      );
    });

    test('a line break in a word does not break the line', () {
      expect(commandLine(const ['printf', 'a\nb\tc']), "printf 'a␊b␉c'");
    });
  });
}

/// The window's smallest height, `AppWindow.minimumHeight` on the host.
abstract final class AppWindowMinimum {
  static const height = 480.0;
}

class _RecordingHost implements PanelHost {
  final List<String> activations = [];
  final List<String> consoles = [];

  @override
  void showProject(String folder) {}

  @override
  void openSection(
    DashboardSection section, {
    DashboardAnchor? anchor,
    String? folder,
    String? session,
    String? incident,
  }) {}

  @override
  Future<bool> activateTerminal(
    String tty, {
    String? job,
    String? typing,
    bool send = false,
    void Function()? onDropped,
  }) async {
    activations.add(tty);
    return true;
  }

  @override
  bool showsAnotherJob(String tty, String job) => false;

  @override
  Future<bool> openConsole(
    String jobId, {
    String? typing,
    bool send = false,
    void Function()? onDropped,
  }) async {
    consoles.add(jobId);
    return true;
  }

  @override
  Future<bool> closeConsole(String tty, {String? project}) async => false;

  @override
  Future<bool> closeConsoleShowing(String jobId) async => false;

  @override
  Future<List<String>> busyCommandsOn(String tty) async => const [];

  @override
  Future<List<String>> busyCommandsShowing(String jobId) async => const [];

  @override
  TrackerHolding? get trackerHolding => null;

  @override
  bool hasFinished(AgentSession session) => false;

  @override
  List<SessionDecision> decisionsOf(Object session) => const [];

  @override
  Future<JobRemoval> removeJob(String jobId, {String? project}) async =>
      const JobRemoved();

  @override
  Future<JobUnload> unloadJob(String jobId) async => const JobUnloaded();

  @override
  void closeCodexWindow(String tty, {String? project}) {}

  @override
  Future<JobRemoval> removeThread(
    String threadId, {
    String? project,
    String? tty,
  }) async => const JobRemoved();

  @override
  List<LaunchLogin> get shownLogins => const [];

  @override
  Future<JobLoginChange> moveJobUnder(String jobId, LaunchLogin login) async =>
      const JobLoginChanged();

  @override
  Future<JobLoginChange> restartJobUnder(
    String jobId,
    LaunchLogin login,
  ) async => const JobLoginChanged();

  @override
  void newSession(NewSessionStart start) {}

  @override
  void newTerminal() {}

  @override
  void showTerminal(String id) {}

  @override
  Future<List<String>> busyCommandsOfTerminal(String id) async => const [];

  @override
  bool terminalKeepsOutput(String id) => false;

  @override
  void closeTerminal(String id) {}

  @override
  void newTerminalBeside(String id) {}

  @override
  void newTerminalIn(String folder) {}

  @override
  void revealTerminal(String id) {}

  @override
  void revealFolder(String folder) {}

  @override
  void openAddress(Uri address) {}

  @override
  CodeEditors get codeEditors => CodeEditors.none;

  @override
  Future<void> openInEditor(BuildContext context, String folder) async {}

  @override
  void showLaunch(String id) {}

  @override
  void resumeThread(String folder, String thread) {}
}
