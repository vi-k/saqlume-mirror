import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/core/ipc/helper_client.dart';

import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/panel_app.dart';
import '../support/snapshot_fixtures.dart';

void main() {
  late FakeHelper helper;

  setUp(() {
    helper = FakeHelper();
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
  });

  Map<String, Object?> readyChallenge({
    String id = 'challenge-1',
    String operation = 'graceful',
    int processCount = 3,
  }) => {
    'id': id,
    'state': 'ready',
    'reason': null,
    'channel': 'local',
    'operation': operation,
    'summary': {'process_count': processCount, 'resident_bytes': 1073741824},
    'expires_at': '2026-08-24T09:01:00.000Z',
  };

  Map<String, Object?> stopResult({
    String id = 'result-1',
    String operation = 'graceful',
    String state = 'partial',
    List<Map<String, Object?>> remaining = const [],
    int exclusions = 0,
  }) => {
    'id': id,
    'operation': operation,
    'state': state,
    'reason': null,
    'exited': [
      {'pid': 100, 'start_time': 1, 'uid': 501},
    ],
    'remaining': remaining,
    'exclusions': [
      for (var index = 0; index < exclusions; index += 1)
        {
          'identity': {'pid': 200 + index, 'start_time': 3, 'uid': 501},
          'reason': 'ownerTerminal',
        },
    ],
    'signal_attempts': <Object?>[],
  };

  /// The stop starts from the panel now: the dashboard's agents page is gone,
  /// and the card of the row carries the mark that kills the session. The
  /// card stands beside the side, so the side stands beside a centre on a
  /// surface as wide as a window.
  Future<AppController> openPanel(
    WidgetTester tester, {
    List<String> muted = const [],
  }) async {
    tester.view.physicalSize = const Size(1200, 620);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      speaksToHost: false,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(PanelApp(controller: controller, withCentre: true));
    await tester.pumpAndSettle();
    helper.publish(
      snapshotJson(
        // Claude's: a codex window has no stop, it unloads (isCodexWindow).
        agents: [agentSessionJson(vendor: 'claude')],
        settings: settingsJson(mutedSessions: muted),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  /// The marks appear in the card of the row the pointer rests on, so the
  /// kill is reached the way the owner reaches it.
  Future<void> pressKill(WidgetTester tester) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('saqlume').first));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('row-stop-session-1')));
    await tester.pumpAndSettle();
  }

  List<String> routes() => helper.requests
      .map((request) => request.type)
      .where((type) => type.contains('stop'))
      .toList();

  /// The stop's requests with the silences around them, each silence by what
  /// it asked for.
  List<String> trail() => [
    for (final request in helper.requests)
      if (request.type == 'set_session_tracking')
        '${request.payload['session_id']} muted ${request.payload['muted']}'
      else if (request.type.contains('stop'))
        request.type,
  ];

  /// A session the owner stops is no longer watched, by the owner's word of
  /// 2026-10-18: «задачу, которую пользователь останавливает сам, надо
  /// переводить в неотслеживаемую». The silence goes before the signal, while
  /// the helper can still read the conversation off the live row and hand
  /// the silence on to the unloaded one.
  testWidgets('a kill stops watching the session before it signals', (
    tester,
  ) async {
    helper.reply('prepare_stop', readyChallenge());
    helper.reply(
      'confirm_stop',
      stopResult(state: 'completed', remaining: const []),
    );
    await openPanel(tester);

    await pressKill(tester);
    expect(trail(), ['prepare_stop']);
    await tester.tap(
      find.widgetWithText(FilledButton, 'Kill the session').last,
    );
    await tester.pumpAndSettle();

    expect(trail(), ['prepare_stop', 'session-1 muted true', 'confirm_stop']);
  });

  /// The review of task 642, finding 1: nor does it go on by itself after an
  /// error.
  testWidgets('a kill of a session that waits ends its wait', (tester) async {
    helper
      ..reply('prepare_stop', readyChallenge())
      ..reply('end_session_wait', {})
      ..reply(
        'confirm_stop',
        stopResult(state: 'completed', remaining: const []),
      );
    await openPanel(tester);
    helper.publish(
      snapshotJson(
        agents: [
          {
            ...agentSessionJson(vendor: 'claude', conversationId: 'conv-1'),
            'resuming': {'episode': 'e1', 'why': 'limit'},
          },
        ],
      ),
    );
    await tester.pumpAndSettle();

    await pressKill(tester);
    await tester.tap(
      find.widgetWithText(FilledButton, 'Kill the session').last,
    );
    await tester.pumpAndSettle();

    expect(
      [
        for (final request in helper.requests)
          if (request.type == 'end_session_wait') request.payload,
      ],
      [
        {'vendor': 'claude', 'session_id': 'conv-1'},
      ],
    );
  });

  /// The second review of it, finding 1, and the third: the row stands
  /// unloaded from the press on and says nothing of an error, nor does one
  /// whose error the window has not heard of yet.
  testWidgets('unloading a session ends its wait', (tester) async {
    helper.reply('end_session_wait', {});
    // The button acts on the one in the centre alone.
    (await openPanel(tester)).showConsole('975e0f1b');
    helper.publish(
      snapshotJson(
        agents: [
          agentSessionJson(
            vendor: 'claude',
            jobId: '975e0f1b',
            conversationId: 'conv-1',
            own: true,
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('saqlume').first));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('row-unload-session-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Unload'));
    await tester.pumpAndSettle();

    expect(
      [
        for (final request in helper.requests)
          if (request.type == 'end_session_wait') request.payload,
      ],
      [
        {'vendor': 'claude', 'session_id': 'conv-1'},
      ],
    );
  });

  /// A kill the helper refused signalled nothing, and the session goes on
  /// being watched.
  testWidgets('a refused kill takes the silence back', (tester) async {
    helper.reply('prepare_stop', readyChallenge());
    helper.reply('confirm_stop', {
      'id': 'result-1',
      'operation': 'graceful',
      'state': 'rejected',
      'reason': 'expired',
      'exited': <Object?>[],
      'remaining': <Object?>[],
      'exclusions': <Object?>[],
      'signal_attempts': <Object?>[],
    });
    await openPanel(tester);

    await pressKill(tester);
    await tester.tap(
      find.widgetWithText(FilledButton, 'Kill the session').last,
    );
    await tester.pumpAndSettle();

    expect(trail(), [
      'prepare_stop',
      'session-1 muted true',
      'confirm_stop',
      'session-1 muted false',
    ]);
  });

  /// One the owner had already stopped watching keeps that silence whatever
  /// the kill comes to, and is not silenced a second time.
  testWidgets('a kill of a session not watched leaves its silence alone', (
    tester,
  ) async {
    helper.reply('prepare_stop', readyChallenge());
    helper.reply('confirm_stop', {
      'id': 'result-1',
      'operation': 'graceful',
      'state': 'rejected',
      'reason': 'expired',
      'exited': <Object?>[],
      'remaining': <Object?>[],
      'exclusions': <Object?>[],
      'signal_attempts': <Object?>[],
    });
    await openPanel(tester, muted: ['session-1']);

    await pressKill(tester);
    await tester.tap(
      find.widgetWithText(FilledButton, 'Kill the session').last,
    );
    await tester.pumpAndSettle();

    expect(trail(), ['prepare_stop', 'confirm_stop']);
  });

  /// A cancelled first dialog signals nothing and silences nothing.
  testWidgets('a kill cancelled in its dialog silences nothing', (
    tester,
  ) async {
    helper.reply('prepare_stop', readyChallenge());
    await openPanel(tester);

    await pressKill(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(trail(), ['prepare_stop']);
  });

  testWidgets('states the graceful sequence before signalling anything', (
    tester,
  ) async {
    helper.reply('prepare_stop', readyChallenge());
    helper.reply(
      'confirm_stop',
      stopResult(state: 'completed', remaining: const []),
    );
    await openPanel(tester);

    await pressKill(tester);

    expect(find.text('3 processes, 1.0 GB resident.'), findsOneWidget);
    expect(
      find.text('Interrupt every process in the tree, deepest first.'),
      findsOneWidget,
    );
    expect(find.text('Terminate whatever is still running.'), findsOneWidget);
    expect(routes(), ['prepare_stop']);

    await tester.tap(
      find.widgetWithText(FilledButton, 'Kill the session').last,
    );
    await tester.pumpAndSettle();

    expect(routes(), ['prepare_stop', 'confirm_stop']);
  });

  /// A stop that left nothing behind has nothing to report: the row says the
  /// session is unloaded. The owner's word of 2026-10-18 about the report:
  /// «где тоже надо нажать кнопку. а зачем?»
  testWidgets('a clean stop ends without a report', (tester) async {
    helper.reply('prepare_stop', readyChallenge());
    helper.reply(
      'confirm_stop',
      stopResult(state: 'completed', remaining: const []),
    );
    await openPanel(tester);

    await pressKill(tester);
    await tester.tap(
      find.widgetWithText(FilledButton, 'Kill the session').last,
    );
    await tester.pumpAndSettle();

    expect(routes(), ['prepare_stop', 'confirm_stop']);
    expect(find.text('The session stopped'), findsNothing);
    expect(find.byType(Dialog), findsNothing);
  });

  /// The press is answered by a round trip to the helper, and the helper of a
  /// busy machine took thirteen seconds to answer it. Until it came back
  /// nothing said anything was happening, and the owner could press again:
  /// «очень долго ждал появления окна. за это время можно несколько раз
  /// нажать». The question is up at the press now, its way on shut until the
  /// helper answers, and the row behind it takes no second press.
  testWidgets('the question is up before the helper answers it', (
    tester,
  ) async {
    helper.reply('prepare_stop', readyChallenge());
    await openPanel(tester);
    helper.hold('prepare_stop');

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.text('saqlume').first));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    final kill = find.byKey(const Key('row-stop-session-1'));

    // The pointer walks onto the card to press, as the owner's does.
    await mouse.moveTo(tester.getCenter(kill));
    await tester.pump();
    await tester.tap(kill);
    await tester.pumpAndSettle();

    expect(find.text('The helper is checking the processes…'), findsOneWidget);
    final go = find.widgetWithText(FilledButton, 'Kill the session');
    expect(tester.widget<FilledButton>(go).onPressed, isNull);
    // A second press lands on the question, not on the row.
    await mouse.moveTo(tester.getCenter(find.text('saqlume').first));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(kill, findsNothing);
    expect(routes(), ['prepare_stop']);

    helper.letGo('prepare_stop');
    await tester.pumpAndSettle();

    expect(find.text('The helper is checking the processes…'), findsNothing);
    expect(find.text('3 processes, 1.0 GB resident.'), findsOneWidget);
    expect(tester.widget<FilledButton>(go).onPressed, isNotNull);
    expect(routes(), ['prepare_stop']);
  });

  /// A refusal that comes while the question is up closes it, and the flow says
  /// why: there is nothing left to agree to.
  testWidgets('a refusal closes the question it came to', (tester) async {
    helper.reply('prepare_stop', {
      'state': 'rejected',
      'operation': 'graceful',
      'reason': 'targetNotFound',
    });
    await openPanel(tester);
    helper.hold('prepare_stop');
    await pressKill(tester);
    expect(find.text('The helper is checking the processes…'), findsOneWidget);

    helper.letGo('prepare_stop');
    await tester.pumpAndSettle();

    expect(find.text('The helper is checking the processes…'), findsNothing);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Kill the session'), findsNothing);
    expect(routes(), ['prepare_stop']);
  });

  /// The way out while the helper is still checking leaves everything running,
  /// and its late answer opens nothing.
  testWidgets('the way out before the answer asks nothing more', (
    tester,
  ) async {
    helper.reply('prepare_stop', readyChallenge());
    await openPanel(tester);
    helper.hold('prepare_stop');
    await pressKill(tester);

    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    helper.letGo('prepare_stop');
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(routes(), ['prepare_stop']);
  });

  /// A desktop dialog with nothing focused answers no key at all: Escape closes
  /// it because the framework says so, and Enter did nothing until something
  /// was reached with Tab. The focus goes to the way out — what waits behind
  /// the other button is not undoable.
  testWidgets('Enter takes the way out of the kill dialog, not the way on', (
    tester,
  ) async {
    helper.reply('prepare_stop', readyChallenge());
    await openPanel(tester);

    await pressKill(tester);
    expect(find.text('3 processes, 1.0 GB resident.'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(find.text('3 processes, 1.0 GB resident.'), findsNothing);
    expect(routes(), ['prepare_stop']);
  });

  testWidgets('signals nothing when the first dialog is cancelled', (
    tester,
  ) async {
    helper.reply('prepare_stop', readyChallenge());
    await openPanel(tester);

    await pressKill(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(routes(), ['prepare_stop']);
  });

  /// The owner's word of 2026-10-30: «сразу делать то, что ожидаем. и только
  /// потом подтверждать (или отвергать)».
  testWidgets('a killed row goes before the helper answers', (tester) async {
    helper.reply('prepare_stop', readyChallenge());
    helper.reply(
      'confirm_stop',
      stopResult(state: 'completed', remaining: const []),
    );
    helper.hold('confirm_stop');
    final controller = await openPanel(tester);

    await pressKill(tester);
    await tester.tap(
      find.widgetWithText(FilledButton, 'Kill the session').last,
    );
    await tester.pumpAndSettle();

    expect(routes(), ['prepare_stop', 'confirm_stop']);
    expect(controller.agentRows, isEmpty, reason: 'not answered yet');
    helper.letGo('confirm_stop');
    await tester.pumpAndSettle();
    // The helper keeps the process a cycle longer; the row stays gone.
    expect(controller.agentRows, isEmpty);
  });

  testWidgets('a row that survived its kill comes back with the report', (
    tester,
  ) async {
    helper.reply('prepare_stop', readyChallenge());
    helper.reply(
      'confirm_stop',
      stopResult(
        remaining: const [
          {'pid': 101, 'start_time': 2, 'uid': 501},
        ],
      ),
    );
    final controller = await openPanel(tester);

    await pressKill(tester);
    await tester.tap(
      find.widgetWithText(FilledButton, 'Kill the session').last,
    );
    await tester.pumpAndSettle();

    expect(find.text('Part of the session is still running'), findsOneWidget);
    expect(controller.agentRows.map((row) => row.id), ['session-1']);
  });

  testWidgets('offers force only for what survived, and asks again', (
    tester,
  ) async {
    helper.replyInTurn('prepare_stop', [readyChallenge()]);
    helper.replyInTurn('confirm_stop', [
      stopResult(
        remaining: const [
          {'pid': 101, 'start_time': 2, 'uid': 501},
        ],
      ),
      stopResult(id: 'result-2', operation: 'force', state: 'completed'),
    ]);
    helper.reply(
      'prepare_force_stop',
      readyChallenge(id: 'challenge-2', operation: 'force', processCount: 1),
    );
    await openPanel(tester);

    await pressKill(tester);
    await tester.tap(
      find.widgetWithText(FilledButton, 'Kill the session').last,
    );
    await tester.pumpAndSettle();

    expect(find.text('Part of the session is still running'), findsOneWidget);
    expect(find.text('PID 101'), findsOneWidget);

    await tester.tap(find.text('Force stop the rest'));
    await tester.pumpAndSettle();

    expect(find.text('Force stop the remaining processes?'), findsOneWidget);
    expect(
      find.textContaining('cannot be caught or delayed'),
      findsOneWidget,
      reason: 'the second confirmation must say what force means',
    );
    expect(routes(), ['prepare_stop', 'confirm_stop', 'prepare_force_stop']);

    await tester.tap(find.widgetWithText(FilledButton, 'Force stop'));
    await tester.pumpAndSettle();

    expect(routes(), [
      'prepare_stop',
      'confirm_stop',
      'prepare_force_stop',
      'confirm_stop',
    ]);
    // The force left nothing either, and says nothing.
    expect(find.text('The session stopped'), findsNothing);
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('leaves the survivors alone when force is declined', (
    tester,
  ) async {
    helper.reply('prepare_stop', readyChallenge());
    helper.reply(
      'confirm_stop',
      stopResult(
        remaining: const [
          {'pid': 101, 'start_time': 2, 'uid': 501},
        ],
      ),
    );
    helper.reply(
      'prepare_force_stop',
      readyChallenge(id: 'challenge-2', operation: 'force', processCount: 1),
    );
    await openPanel(tester);

    await pressKill(tester);
    await tester.tap(
      find.widgetWithText(FilledButton, 'Kill the session').last,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Force stop the rest'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Leave them running'));
    await tester.pumpAndSettle();

    expect(routes(), ['prepare_stop', 'confirm_stop', 'prepare_force_stop']);
  });

  /// The panel is another engine in another window: a modal in this one does
  /// not hold it, and a click in it asks the host to open a section here. The
  /// agents page then leaves, and with it the context the flow was standing on
  /// — while the kill it had already asked for was in flight. What used to
  /// leave with the page was the report of that kill and the offer to force
  /// what survived it: the tree was dead and the owner was told nothing.
  testWidgets('the report of a kill outlives the section it was started from', (
    tester,
  ) async {
    helper.reply('prepare_stop', readyChallenge());
    helper.reply(
      'confirm_stop',
      stopResult(
        remaining: const [
          {'pid': 101, 'start_time': 2, 'uid': 501},
        ],
      ),
    );
    await openPanel(tester);
    helper.hold('confirm_stop');

    await pressKill(tester);
    await tester.tap(
      find.widgetWithText(FilledButton, 'Kill the session').last,
    );
    await tester.pump();

    // The rows go on moving under the report: the panel is live, and the kill
    // it is reporting on is the reason they move.
    helper.publish(snapshotJson(agents: const []));
    await tester.pumpAndSettle();

    helper.letGo('confirm_stop');
    await tester.pumpAndSettle();

    expect(routes(), ['prepare_stop', 'confirm_stop']);
    expect(find.text('Part of the session is still running'), findsOneWidget);
    expect(find.text('PID 101'), findsOneWidget);
    expect(find.text('Force stop the rest'), findsOneWidget);
  });

  /// The list of survivors beside this one has said «and N more» since it was
  /// written. This one cut at eight and said nothing — in the report of a kill,
  /// about the processes deliberately left alive.
  testWidgets('says how many processes it left out of the list', (
    tester,
  ) async {
    helper.reply('prepare_stop', readyChallenge());
    helper.reply(
      'confirm_stop',
      stopResult(state: 'completed', exclusions: 11),
    );
    await openPanel(tester);

    await pressKill(tester);
    await tester.tap(
      find.widgetWithText(FilledButton, 'Kill the session').last,
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('PID 200'), findsOneWidget);
    expect(find.textContaining('PID 207'), findsOneWidget);
    expect(find.textContaining('PID 208'), findsNothing);
    expect(find.text('and 3 more'), findsOneWidget);
  });

  testWidgets('says why the helper refused rather than claiming a stop', (
    tester,
  ) async {
    helper.reply('prepare_stop', {
      'id': null,
      'state': 'rejected',
      'reason': 'unsafeTarget',
      'channel': 'local',
      'operation': 'graceful',
      'summary': null,
      'expires_at': null,
    });
    await openPanel(tester);

    await pressKill(tester);

    expect(find.text('saqlume will not stop this session'), findsOneWidget);
    expect(find.textContaining('must not signal'), findsOneWidget);
    expect(routes(), ['prepare_stop']);
  });

  /// The vocabulary of a result is not the vocabulary of a refused challenge.
  /// Both were read through the table written for the latter, so this sentence
  /// used to come out as «The helper refused the request» — in the report of a
  /// kill that never happened, about a confirmation the owner could simply have
  /// given again.
  testWidgets('a confirmation that expired says so in its own words', (
    tester,
  ) async {
    helper.reply('prepare_stop', readyChallenge());
    helper.reply('confirm_stop', {
      'id': 'result-1',
      'operation': 'graceful',
      'state': 'rejected',
      'reason': 'expired',
      'exited': <Object?>[],
      'remaining': <Object?>[],
      'exclusions': <Object?>[],
      'signal_attempts': <Object?>[],
    });
    await openPanel(tester);

    await pressKill(tester);
    await tester.tap(
      find.widgetWithText(FilledButton, 'Kill the session').last,
    );
    await tester.pumpAndSettle();

    expect(find.text('saqlume did not stop the session'), findsOneWidget);
    expect(
      find.text(
        'The confirmation expired before it was used. Stop the session again.',
      ),
      findsOneWidget,
    );
    expect(find.text('The helper refused the request.'), findsNothing);
    expect(find.text('Force stop the rest'), findsNothing);
  });

  /// A refusal has nothing to escalate from, whatever survived: the helper
  /// signalled nothing, so «force stop the rest» would force a stop that never
  /// started.
  testWidgets('a refusal offers nothing to force, even with survivors', (
    tester,
  ) async {
    helper.reply('prepare_stop', readyChallenge());
    helper.reply('confirm_stop', {
      'id': 'result-1',
      'operation': 'graceful',
      'state': 'rejected',
      'reason': 'auditUnavailable',
      'exited': <Object?>[],
      'remaining': [
        {'pid': 101, 'start_time': 2, 'uid': 501},
      ],
      'exclusions': <Object?>[],
      'signal_attempts': <Object?>[],
    });
    await openPanel(tester);

    await pressKill(tester);
    await tester.tap(
      find.widgetWithText(FilledButton, 'Kill the session').last,
    );
    await tester.pumpAndSettle();

    expect(
      find.textContaining('could not write down what it was about to do'),
      findsOneWidget,
    );
    expect(find.text('Force stop the rest'), findsNothing);
  });

  /// A word from a later helper is still a refusal, and the general sentence is
  /// what the owner can act on.
  testWidgets('a reason this build cannot name keeps the dialog whole', (
    tester,
  ) async {
    helper.reply('prepare_stop', {
      'id': null,
      'state': 'rejected',
      'reason': 'somethingLaterBuildsKnow',
      'channel': 'local',
      'operation': 'graceful',
      'summary': null,
      'expires_at': null,
    });
    await openPanel(tester);

    await pressKill(tester);

    expect(find.text('saqlume will not stop this session'), findsOneWidget);
    expect(find.text('The helper refused the request.'), findsOneWidget);
  });
}
