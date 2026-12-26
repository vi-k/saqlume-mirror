import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/agents/desk/consent.dart';
import 'package:saqlume/agents/desk/run_book.dart';
import 'package:saqlume/agents/desk/run_journal.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/model/settings.dart';
import 'package:saqlume/dashboard/desktop_controls.dart';
import 'package:saqlume/l10n/app_localizations.dart';

import '../support/centre_app.dart';
import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/hand_ticker.dart';
import '../support/snapshot_fixtures.dart';

/// The «Agents» card of Settings: the capture policy, the run policy and the
/// journal of the commands agents asked the window to run.
void main() {
  late FakeHelper helper;
  late FakeNativeHost native;
  late Directory root;
  final words = lookupAppLocalizations(const Locale('en'));

  setUp(() {
    helper = FakeHelper();
    native = FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
    root = Directory.systemTemp.createTempSync('saqlume-agent-commands-');
    addTearDown(() => root.deleteSync(recursive: true));
  });

  /// A record the way the journal keeps it; [at] is when it was asked.
  RunRecord record(
    String id, {
    required DateTime at,
    required RunStatus status,
    String? sessionName = 'saqlume',
    String? sessionCwd = '~/development/my/saqlume',
    List<String> argv = const ['flutter', 'test'],
    int? exitCode,
  }) => RunRecord(
    runId: id,
    sessionId: 'session-$id',
    sessionName: sessionName,
    sessionCwd: sessionCwd,
    cwd: root.path,
    argv: argv,
    reason: 'run the tests',
    status: status,
    outputPath: '${root.path}/runs/$id.log',
    askedAt: at,
    exitCode: exitCode,
    endedAt: status.isFinal ? at : null,
  );

  /// The settings page, over a run book that holds [records] when there are
  /// any, and over none at all, as the app's own tests have it, when not.
  Future<AppController> openSettings(
    WidgetTester tester, {
    List<RunRecord>? records,
    Map<String, Object?>? settings,
    AgentRunPolicy policy = AgentRunPolicy.ask,
    RunSpawner? spawn,
  }) async {
    tester.view.physicalSize = const Size(1400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    RunBook? runs;
    if (records != null) {
      final folder = Directory('${root.path}/runs')..createSync();
      File('${folder.path}/runs.json').writeAsStringSync(
        jsonEncode({
          'records': [for (final record in records) record.toJson()],
        }),
      );
      runs = (await tester.runAsync(
        () async => RunBook(
          journal: await RunJournal.open(folder),
          consent: Consent(() => policy),
          spawn:
              spawn ??
              (_, _, {required workingDirectory, required environment}) =>
                  throw const ProcessException('none', []),
          environment: Future.value(const {}),
        ),
      ))!;
      addTearDown(runs.dispose);
    }
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      ticker: noTicker,
      runs: runs,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(CentreApp(controller: controller));
    await tester.pumpAndSettle();
    helper.publish(snapshotJson(settings: settings));
    await tester.pumpAndSettle();
    controller.openSection(DashboardSection.settings);
    await tester.pumpAndSettle();
    return controller;
  }

  Future<void> reveal(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      240,
      scrollable: find
          .descendant(
            of: find.byType(SingleChildScrollView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
  }

  Map<String, Object?> sentSettings() => helper.requests
      .lastWhere((request) => request.type == 'change_setting')
      .payload;

  testWidgets('the capture segments offer three choices and write one', (
    tester,
  ) async {
    helper.reply('change_setting', settingsJson(agentCapturePolicy: 'deny'));
    await openSettings(tester);
    final captures = find.byKey(const Key('setting-agent-capture-policy'));
    await reveal(tester, captures);
    // «Ask» is what a setting never touched holds.
    expect(tester.widget<DesktopSegments<AgentRunPolicy>>(captures).selected, {
      AgentRunPolicy.ask,
    });
    expect(find.text(words.settingsAgentCapturePolicy), findsOneWidget);
    for (final segment in [
      words.settingsAgentCapturePolicyAsk,
      words.settingsAgentCapturePolicyAllow,
      words.settingsAgentCapturePolicyDeny,
    ]) {
      expect(
        find.descendant(of: captures, matching: find.text(segment)),
        findsOneWidget,
      );
    }

    await tester.tap(
      find.descendant(
        of: captures,
        matching: find.text(words.settingsAgentCapturePolicyDeny),
      ),
    );
    await tester.pumpAndSettle();

    expect(sentSettings(), {'key': 'agents.take_pictures', 'value': 'deny'});
    // The segments show what the next snapshot says, not what was pressed.
    helper.publish(
      snapshotJson(settings: settingsJson(agentCapturePolicy: 'deny')),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<DesktopSegments<AgentRunPolicy>>(captures).selected, {
      AgentRunPolicy.deny,
    });
  });

  group('the right to record the screen', () {
    testWidgets('granted is said, with nothing to press', (tester) async {
      native.reply('screenRecordingAllowed', true);
      await openSettings(tester);
      await reveal(tester, find.text(words.settingsScreenRecordingGranted));

      expect(find.text(words.settingsScreenRecordingMissing), findsNothing);
      expect(find.text(words.settingsScreenRecordingGrant), findsNothing);
    });

    testWidgets('missing is said, and «Grant» asks macOS', (tester) async {
      native
        ..reply('screenRecordingAllowed', false)
        ..reply('askForScreenRecording', null);
      await openSettings(tester);
      await reveal(tester, find.text(words.settingsScreenRecordingMissing));
      expect(find.text(words.settingsScreenRecordingHint), findsOneWidget);

      await tester.tap(find.text(words.settingsScreenRecordingGrant));
      await tester.pumpAndSettle();

      expect(
        native.calls.where((call) => call.method == 'askForScreenRecording'),
        hasLength(1),
      );
    });

    // The owner turns the switch in System Settings and comes back: the card
    // asks again rather than say what it said before he left.
    testWidgets('is asked again when the app comes back to the front', (
      tester,
    ) async {
      native.reply('screenRecordingAllowed', false);
      await openSettings(tester);
      await reveal(tester, find.text(words.settingsScreenRecordingMissing));

      native.reply('screenRecordingAllowed', true);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(find.text(words.settingsScreenRecordingGranted), findsOneWidget);
    });
  });

  testWidgets('the policy segments show the setting and write the choice', (
    tester,
  ) async {
    helper.reply('change_setting', settingsJson(agentRunPolicy: 'deny'));
    await openSettings(tester);
    final policy = find.byKey(const Key('setting-agent-run-policy'));
    await reveal(tester, policy);
    expect(tester.widget<DesktopSegments<AgentRunPolicy>>(policy).selected, {
      AgentRunPolicy.ask,
    });
    expect(find.text(words.settingsAgentPolicyAsk), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: policy,
        matching: find.text(words.settingsAgentPolicyDeny),
      ),
    );
    await tester.pumpAndSettle();

    expect(sentSettings(), {'key': 'agents.run_commands', 'value': 'deny'});
    helper.publish(
      snapshotJson(settings: settingsJson(agentRunPolicy: 'deny')),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<DesktopSegments<AgentRunPolicy>>(policy).selected, {
      AgentRunPolicy.deny,
    });
  });

  testWidgets('the policy segments offer the three answers', (tester) async {
    await openSettings(tester, settings: settingsJson(agentRunPolicy: 'allow'));
    final policy = find.byKey(const Key('setting-agent-run-policy'));
    await reveal(tester, policy);

    expect(tester.widget<DesktopSegments<AgentRunPolicy>>(policy).selected, {
      AgentRunPolicy.allow,
    });
    for (final label in [
      words.settingsAgentPolicyAsk,
      words.settingsAgentPolicyAllow,
      words.settingsAgentPolicyDeny,
    ]) {
      // «Always allow» is the pictures' word too, in segments of their own.
      expect(
        find.descendant(of: policy, matching: find.text(label)),
        findsOneWidget,
      );
    }
  });

  testWidgets('the journal lists the runs newest first with time, session, '
      'command, status and code', (tester) async {
    await openSettings(
      tester,
      records: [
        record(
          'run-1',
          at: DateTime(2026, 10, 19, 9, 5),
          status: RunStatus.exited,
          exitCode: 3,
          argv: const ['flutter', 'test', 'test/dashboard'],
        ),
        record(
          'run-2',
          at: DateTime(2026, 10, 19, 11, 30),
          status: RunStatus.denied,
          sessionName: null,
          sessionCwd: '~/development/tez/app',
          argv: const ['sh', 'bench.sh'],
        ),
        record(
          'run-3',
          at: DateTime(2026, 10, 19, 10, 15),
          status: RunStatus.spawnFailed,
          sessionName: 'bench17',
          argv: const ['nothing'],
        ),
      ],
    );
    await reveal(tester, find.byKey(const Key('agent-run-run-2')));

    final order = [
      for (final id in ['run-1', 'run-2', 'run-3'])
        (id, tester.getTopLeft(find.byKey(Key('agent-run-$id'))).dy),
    ]..sort((a, b) => a.$2.compareTo(b.$2));
    expect([for (final (id, _) in order) id], ['run-2', 'run-3', 'run-1']);

    Finder inRow(String id, String text) => find.descendant(
      of: find.byKey(Key('agent-run-$id')),
      matching: find.text(text),
    );
    // A session with no name is named by its folder.
    expect(inRow('run-2', '~/development/tez/app'), findsOneWidget);
    expect(inRow('run-2', 'sh bench.sh'), findsOneWidget);
    expect(inRow('run-2', 'Oct 19 11:30'), findsOneWidget);
    expect(inRow('run-2', words.runStatusDenied), findsOneWidget);

    expect(inRow('run-3', 'bench17'), findsOneWidget);
    expect(inRow('run-3', words.runStatusSpawnFailed), findsOneWidget);

    expect(inRow('run-1', 'saqlume'), findsOneWidget);
    expect(inRow('run-1', 'flutter test test/dashboard'), findsOneWidget);
    expect(inRow('run-1', 'Oct 19 09:05'), findsOneWidget);
    expect(inRow('run-1', words.runStatusExited), findsOneWidget);
    expect(inRow('run-1', words.runExitCode(3)), findsOneWidget);
    // Only a run that has a code shows one.
    expect(inRow('run-2', words.runExitCode(3)), findsNothing);
    expect(find.text(words.settingsAgentJournalEmpty), findsNothing);
  });

  /// Runs asked at the same moment keep the journal's own order, newest
  /// first, however many there are: a sort that is not stable may shuffle
  /// them once the list is longer than a short one.
  testWidgets('runs asked at the same moment keep the journal order', (
    tester,
  ) async {
    const count = RunJournal.keep;
    final ids = [for (var i = 0; i < count; i++) 'run-$i'];
    await openSettings(
      tester,
      records: [
        for (final (i, id) in ids.indexed)
          record(
            id,
            // Ten to a minute, the latest minute first, as the journal has it.
            at: DateTime(2026, 10, 19, 9, (count - 1 - i) ~/ 10),
            status: RunStatus.denied,
          ),
      ],
    );

    final order = [
      for (final id in ids)
        (id, tester.getTopLeft(find.byKey(Key('agent-run-$id'))).dy),
    ]..sort((a, b) => a.$2.compareTo(b.$2));
    expect([for (final (id, _) in order) id], ids);
  });

  /// A status wider than its column wraps rather than take the command's
  /// room. The test font draws every glyph a square, so «Did not start» is
  /// wider here than any status is in the system font.
  testWidgets('a long status wraps within its column', (tester) async {
    await openSettings(
      tester,
      records: [
        record(
          'run-1',
          at: DateTime(2026, 10, 19, 9, 5),
          status: RunStatus.spawnFailed,
        ),
      ],
    );
    final status = find.descendant(
      of: find.byKey(const Key('agent-run-run-1')),
      matching: find.text(words.runStatusSpawnFailed),
    );
    await reveal(tester, status);

    expect(tester.getSize(status).width, lessThanOrEqualTo(120));
  });

  /// The card writes the setting, and the snapshot that carries it back is
  /// what answers a run still waiting: «Always deny» denies it.
  testWidgets('«Always deny» on the card denies a run still waiting', (
    tester,
  ) async {
    helper.reply('change_setting', settingsJson(agentRunPolicy: 'deny'));
    final controller = await openSettings(tester, records: const []);
    // The session that asks is alive, or the snapshot withdraws its run first.
    helper.publish(snapshotJson(agents: [agentSessionJson()]));
    await tester.pumpAndSettle();
    final asked = (await tester.runAsync(
      () => controller.runs!.ask(
        RunAsk(
          sessionId: 'session-1',
          sessionName: 'bench17',
          sessionCwd: null,
          argv: const ['sh', 'run.sh'],
          cwd: root.path,
          reason: 'measure',
        ),
      ),
    ))!;
    await tester.pumpAndSettle();
    final row = find.byKey(Key('agent-run-${asked.runId}'));
    await reveal(tester, row);
    expect(
      find.descendant(
        of: row,
        matching: find.text(words.runStatusAwaitingOwner),
      ),
      findsOneWidget,
    );

    final policy = find.byKey(const Key('setting-agent-run-policy'));
    await reveal(tester, policy);
    await tester.tap(
      find.descendant(
        of: policy,
        matching: find.text(words.settingsAgentPolicyDeny),
      ),
    );
    await tester.pumpAndSettle();
    expect(sentSettings(), {'key': 'agents.run_commands', 'value': 'deny'});
    helper.publish(
      snapshotJson(
        agents: [agentSessionJson()],
        settings: settingsJson(agentRunPolicy: 'deny'),
      ),
    );
    // The denial is written to the journal's file before it is told.
    await tester.runAsync(() async {
      for (var tries = 0; tries < 100; tries++) {
        if (controller.runs!.records.single.status == RunStatus.denied) break;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await tester.pumpAndSettle();

    expect(controller.runs!.records.single.status, RunStatus.denied);
    expect(
      find.descendant(of: row, matching: find.text(words.runStatusDenied)),
      findsOneWidget,
    );
  });

  // Final review I2: the journal shows a command as the plaque did.
  testWidgets('the journal writes a command as the plaque does: quoted words '
      'and nothing invisible', (tester) async {
    await openSettings(
      tester,
      records: [
        record(
          'run-1',
          at: DateTime(2026, 10, 19, 9, 5),
          status: RunStatus.exited,
          argv: const ['sh', '-c', 'echo ok \u202E; rm x', 'two words'],
        ),
      ],
    );
    await reveal(tester, find.byKey(const Key('agent-run-run-1')));

    expect(
      find.descendant(
        of: find.byKey(const Key('agent-run-run-1')),
        matching: find.text(r"sh -c 'echo ok \u{202E}; rm x' 'two words'"),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a status is told in the catalogue\'s words, one for each', (
    tester,
  ) async {
    final statuses = RunStatus.values;
    await openSettings(
      tester,
      records: [
        for (final (i, status) in statuses.indexed)
          record(
            'run-$i',
            at: DateTime(2026, 10, 19, 8, i),
            status: status,
            exitCode: status == RunStatus.exited ? 0 : null,
          ),
      ],
    );
    await reveal(tester, find.byKey(const Key('agent-run-run-0')));

    // A journal opened by a new window says an unanswered run is withdrawn
    // and a running one lost: those two words stand for their records here.
    final shown = {
      for (final (i, status) in statuses.indexed)
        i: switch (status) {
          RunStatus.awaitingOwner => RunStatus.withdrawn,
          RunStatus.running => RunStatus.lost,
          _ => status,
        },
    };
    for (final MapEntry(key: i, value: status) in shown.entries) {
      final label = switch (status) {
        RunStatus.awaitingOwner => words.runStatusAwaitingOwner,
        RunStatus.running => words.runStatusRunning,
        RunStatus.exited => words.runStatusExited,
        RunStatus.denied => words.runStatusDenied,
        RunStatus.withdrawn => words.runStatusWithdrawn,
        RunStatus.stopped => words.runStatusStopped,
        RunStatus.lost => words.runStatusLost,
        RunStatus.spawnFailed => words.runStatusSpawnFailed,
      };
      expect(
        find.descendant(
          of: find.byKey(Key('agent-run-run-$i')),
          matching: find.text(label),
        ),
        findsOneWidget,
        reason: 'run-$i is $status',
      );
    }
    expect(find.text(RunStatus.spawnFailed.wireName), findsNothing);
    expect(find.text(words.runStop), findsNothing, reason: 'nothing goes');
  });

  /// The owner's word of 2026-11-01: a text button under the status of a
  /// run that goes, ending it with no question asked.
  testWidgets('«Stop» under a running command ends it', (tester) async {
    final started = <Process>[];
    final controller = await openSettings(
      tester,
      records: const [],
      policy: AgentRunPolicy.allow,
      spawn: (_, _, {required workingDirectory, required environment}) async {
        final process = await Process.start('sleep', [
          '30',
        ], workingDirectory: workingDirectory);
        started.add(process);
        return process;
      },
    );
    helper.publish(snapshotJson(agents: [agentSessionJson()]));
    await tester.pumpAndSettle();
    final asked = (await tester.runAsync(
      () => controller.runs!.ask(
        RunAsk(
          sessionId: 'session-1',
          sessionName: 'bench17',
          sessionCwd: null,
          argv: const ['sleep', '30'],
          cwd: root.path,
          reason: 'wait',
        ),
      ),
    ))!;
    await tester.runAsync(() async {
      for (var tries = 0; tries < 250 && started.isEmpty; tries++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    expect(started, hasLength(1));
    addTearDown(() => started.single.kill(ProcessSignal.sigkill));
    await tester.pumpAndSettle();
    final row = find.byKey(Key('agent-run-${asked.runId}'));
    await reveal(tester, row);
    expect(
      find.descendant(of: row, matching: find.text(words.runStatusRunning)),
      findsOneWidget,
    );

    await tester.tap(find.byKey(Key('agent-run-stop-${asked.runId}')));
    final exit = await tester.runAsync(
      () => started.single.exitCode.timeout(const Duration(seconds: 5)),
    );
    await tester.runAsync(() async {
      for (var tries = 0; tries < 100; tries++) {
        if (controller.runs!.records.single.status == RunStatus.stopped) break;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await tester.pumpAndSettle();

    expect(exit, -ProcessSignal.sigterm.signalNumber);
    expect(
      find.descendant(of: row, matching: find.text(words.runStatusStopped)),
      findsOneWidget,
    );
    expect(find.text(words.runStop), findsNothing, reason: 'it has ended');
  });

  testWidgets('the journal takes a new run when the run book tells of it', (
    tester,
  ) async {
    final controller = await openSettings(tester, records: const []);
    await reveal(tester, find.text(words.settingsAgentJournalEmpty));

    final asked = await tester.runAsync(
      () => controller.runs!.ask(
        RunAsk(
          sessionId: 'session-1',
          sessionName: 'bench17',
          sessionCwd: null,
          argv: const ['sh', 'run.sh'],
          cwd: root.path,
          reason: 'measure',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(words.settingsAgentJournalEmpty), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(Key('agent-run-${asked!.runId}')),
        matching: find.text(words.runStatusAwaitingOwner),
      ),
      findsOneWidget,
    );
  });

  /// Final review N5: the session is named as the plaque named it, with
  /// nothing in its name the owner could not see.
  testWidgets('a session name shows what would hide in it', (tester) async {
    await openSettings(
      tester,
      records: [
        record(
          'run-1',
          at: DateTime(2026, 10, 19, 9, 5),
          status: RunStatus.denied,
          sessionName: 'bench\u202E71',
        ),
        record(
          'run-2',
          at: DateTime(2026, 10, 19, 9),
          status: RunStatus.denied,
          sessionName: null,
          sessionCwd: '~/x\u2028y',
        ),
      ],
    );
    await reveal(tester, find.byKey(const Key('agent-run-run-2')));

    expect(find.text(r'bench\u{202E}71'), findsOneWidget);
    expect(find.text(r'~/x\u{2028}y'), findsOneWidget);
  });

  testWidgets('an empty journal says no command was run', (tester) async {
    await openSettings(tester, records: const []);
    await reveal(tester, find.text(words.settingsAgentJournalEmpty));

    expect(find.text(words.settingsAgentJournalEmpty), findsOneWidget);
  });

  testWidgets('with no run book at all the journal is empty too', (
    tester,
  ) async {
    await openSettings(tester);
    await reveal(tester, find.text(words.settingsAgentJournalEmpty));

    expect(find.text(words.settingsAgentJournalEmpty), findsOneWidget);
  });
}
