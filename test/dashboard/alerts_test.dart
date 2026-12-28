import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart';
import 'package:saqlume/shared/charts/metric_chart.dart';

import '../support/centre_app.dart';
import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/snapshot_fixtures.dart';

/// An alert is the one thing on this panel that has somewhere else to go. It
/// names a rule and a measurement, and the owner carries that into a note, a
/// message or a search — which a label he cannot select turns into retyping off
/// the screen by eye.
void main() {
  late FakeHelper helper;

  setUp(() {
    helper = FakeHelper();
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
  });

  Future<void> openAlerts(
    WidgetTester tester, {
    Map<String, Object?>? incident,
  }) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(CentreApp(controller: controller));
    await tester.pumpAndSettle();
    helper.publish(
      snapshotJson(
        incidents: [
          incident ??
              incidentJson(
                ruleId: 'suspected_agent_loop',
                message:
                    'Agent is using 1.05 cores; '
                    'last hook progress was 1 seconds ago.',
              ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    controller.openSection(DashboardSection.alerts);
    await tester.pumpAndSettle();
  }

  Future<void> openRecovered(
    WidgetTester tester, {
    required Map<String, Object?> incident,
  }) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    helper.reply('query_incidents', {
      'incidents': [incident],
    });
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(CentreApp(controller: controller));
    await tester.pumpAndSettle();
    helper.publish(snapshotJson());
    await tester.pumpAndSettle();
    controller.openSection(DashboardSection.alerts);
    await tester.pumpAndSettle();
  }

  /// «при нажатии на происшествие переходи на соответствующее
  /// происшествие» (the owner, 2026-11-12): the page scrolls to it and lights
  /// it, and lights no other.
  testWidgets('opened for an incident, the page goes to it and lights it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    helper.reply('query_incidents', {
      'incidents': [
        for (var index = 0; index < 40; index += 1)
          incidentJson(
            id: 'incident-$index',
            status: 'recovered',
            closedAt: fixedCapturedAt,
          ),
      ],
    });
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(CentreApp(controller: controller));
    await tester.pumpAndSettle();
    helper.publish(snapshotJson());
    await tester.pumpAndSettle();
    Finder card(int index) =>
        find.byKey(ValueKey('alerts-incident-incident-$index'));
    Color line(int index) {
      final box = tester.widget<Container>(
        find
            .descendant(of: card(index), matching: find.byType(Container))
            .first,
      );
      return ((box.decoration! as BoxDecoration).border! as Border).top.color;
    }

    controller.openSection(DashboardSection.alerts, incident: 'incident-30');
    await tester.pumpAndSettle();

    final primary = Theme.of(tester.element(card(30))).colorScheme.primary;
    final rect = tester.getRect(card(30));
    expect(rect.top, greaterThanOrEqualTo(0));
    expect(rect.bottom, lessThanOrEqualTo(900), reason: 'scrolled to');
    expect(line(30), primary);
    expect(line(0), isNot(primary));
    expect(controller.incidentAsked, isNull, reason: 'shown, so given up');

    // Opened for nothing, the page lights nothing.
    controller.openSection(DashboardSection.overview);
    await tester.pumpAndSettle();
    controller.openSection(DashboardSection.alerts);
    await tester.pumpAndSettle();
    expect(line(0), isNot(primary));
    expect(controller.incidentAsked, isNull);
  });

  /// «Раньше» read as «and that is all there was»: the list stopped at fifty
  /// and said nothing about the rest. The cut stays — thirty days of incidents
  /// is a page nobody scrolls — but a cut that says nothing is a claim about
  /// the machine that is not true.
  testWidgets('says how many earlier alerts it is not showing', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    helper.reply('query_incidents', {
      'incidents': [
        for (var index = 0; index < 62; index += 1)
          incidentJson(
            id: 'incident-$index',
            status: 'recovered',
            closedAt: fixedCapturedAt,
          ),
      ],
    });
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(CentreApp(controller: controller));
    await tester.pumpAndSettle();
    helper.publish(snapshotJson());
    await tester.pumpAndSettle();
    controller.openSection(DashboardSection.alerts);
    await tester.pumpAndSettle();

    expect(find.text('and 12 more, not shown'), findsOneWidget);
  });

  testWidgets('a recovered alert says what it opened with', (tester) async {
    await openRecovered(
      tester,
      incident: incidentJson(
        ruleId: 'suspected_agent_loop',
        status: 'recovered',
        message:
            'Agent is using 1.05 cores; '
            'last hook progress was 1 seconds ago.',
        openedMessage:
            'Agent is using 3.20 cores; '
            'last hook progress was 1240 seconds ago.',
      ),
    );

    // The reading that closed it explains nothing: the rule cannot fire under
    // ten minutes of hook silence, so one second ago was never the cause.
    expect(find.textContaining('3.20 cores'), findsOneWidget);
    expect(find.textContaining('1.05 cores'), findsNothing);
  });

  /// A card about something that ended is read as history. Said in the present
  /// it tells the owner about now — «the processor is loaded» about an hour that
  /// is over — and every reason a rule can open on has a past form for exactly
  /// that.
  testWidgets('a finished alert speaks in the past tense', (tester) async {
    await openRecovered(
      tester,
      incident: incidentJson(
        ruleId: 'host_cpu_sustained',
        status: 'recovered',
        openedAt: '2026-08-24T07:40:00.000Z',
        closedAt: '2026-08-24T08:20:00.000Z',
        message: 'Host CPU is 20% of the machine.',
        openedMessage: 'Host CPU is 91% of the machine.',
        openedReason: {'code': 'hostCPUBusy'},
        openedMeasurements: [
          {'subject': 'machineCPU', 'unit': 'percentOfMachine', 'number': 91},
        ],
      ),
    );

    expect(find.textContaining('was 91% of the machine'), findsOneWidget);
    expect(find.textContaining('is 91% of the machine'), findsNothing);
  });

  /// And it says when it ran. «Two hours ago» on something that lasted a minute
  /// is a fact about the reading rather than about the trouble.
  ///
  /// The day is written only where the reader would otherwise have to guess it,
  /// by the owner's word: nothing for today, once in front for another single
  /// day, at both ends across midnight. Every expected string is built here
  /// rather than spelled out — the card says the owner's own clock, and a case
  /// that spelled one zone's answer would fail on a runner in another.
  String clock(String moment) =>
      DateFormat.Hm('en').format(DateTime.parse(moment).toLocal());
  String dayAndClock(String moment) =>
      DateFormat.MMMd('en').add_Hm().format(DateTime.parse(moment).toLocal());
  String day(String moment) =>
      DateFormat.MMMd('en').format(DateTime.parse(moment).toLocal());

  Map<String, Object?> finished(String openedAt, String closedAt) =>
      incidentJson(
        ruleId: 'host_cpu_sustained',
        status: 'recovered',
        openedAt: openedAt,
        closedAt: closedAt,
        openedMessage: 'Host CPU is 91% of the machine.',
      );

  testWidgets('a finished alert today says the hours and not the day', (
    tester,
  ) async {
    // The snapshot's own clock is 2026-08-24T09:00Z, so this ran today.
    await openRecovered(
      tester,
      incident: finished(
        '2026-08-24T07:40:00.000Z',
        '2026-08-24T08:20:00.000Z',
      ),
    );

    expect(
      find.textContaining(
        'from ${clock('2026-08-24T07:40:00.000Z')} '
        'to ${clock('2026-08-24T08:20:00.000Z')}',
      ),
      findsOneWidget,
    );
  });

  testWidgets('a finished alert on another day names it once', (tester) async {
    await openRecovered(
      tester,
      incident: finished(
        '2026-08-22T07:40:00.000Z',
        '2026-08-22T08:20:00.000Z',
      ),
    );

    expect(
      find.textContaining(
        '${day('2026-08-22T07:40:00.000Z')}, '
        'from ${clock('2026-08-22T07:40:00.000Z')} '
        'to ${clock('2026-08-22T08:20:00.000Z')}',
      ),
      findsOneWidget,
    );
  });

  testWidgets('a finished alert across midnight names both days', (
    tester,
  ) async {
    await openRecovered(
      tester,
      incident: finished(
        '2026-08-22T10:00:00.000Z',
        '2026-08-23T10:00:00.000Z',
      ),
    );

    expect(
      find.textContaining(
        'from ${dayAndClock('2026-08-22T10:00:00.000Z')} '
        'to ${dayAndClock('2026-08-23T10:00:00.000Z')}',
      ),
      findsOneWidget,
    );
  });

  /// The reader is here now, so the day at the end of a stretch that ended today
  /// tells him what he already knows. By the owner's word: «from Aug 23 15:00 to
  /// 14:00», with the second day left off.
  testWidgets('a stretch that ended today leaves the second day off', (
    tester,
  ) async {
    await openRecovered(
      tester,
      incident: finished(
        '2026-08-23T10:00:00.000Z',
        '2026-08-24T08:20:00.000Z',
      ),
    );

    expect(
      find.textContaining(
        'from ${dayAndClock('2026-08-23T10:00:00.000Z')} '
        'to ${clock('2026-08-24T08:20:00.000Z')}',
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining('to ${dayAndClock('2026-08-24T08:20:00.000Z')}'),
      findsNothing,
    );
  });

  /// The run died with this one open, and nobody saw the condition end. The card
  /// must not say the word that means somebody did.
  testWidgets('an interrupted alert does not read as a recovery', (
    tester,
  ) async {
    await openRecovered(
      tester,
      incident: incidentJson(
        ruleId: 'memory_pressure',
        status: 'interrupted',
        closedAt: fixedCapturedAt,
      ),
    );

    expect(find.textContaining('interrupted'), findsOneWidget);
    expect(find.textContaining('recovered'), findsNothing);
  });

  /// How long it really held is not known — only that it held at least until the
  /// run stopped sampling. The dialog has to say the boundary, not the number.
  testWidgets('an interrupted alert says it held at least that long', (
    tester,
  ) async {
    await openRecovered(
      tester,
      incident: incidentJson(
        ruleId: 'memory_pressure',
        status: 'interrupted',
        closedAt: fixedCapturedAt,
      ),
    );

    await tester.tap(find.byTooltip('What this means'));
    await tester.pumpAndSettle();

    expect(find.textContaining('held for at least'), findsOneWidget);
  });

  testWidgets('an alert still open says what it says now', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(CentreApp(controller: controller));
    await tester.pumpAndSettle();
    helper.publish(
      snapshotJson(
        incidents: [
          incidentJson(
            message:
                'Agent is using 2.10 cores; '
                'last hook progress was 1800 seconds ago.',
            openedMessage:
                'Agent is using 3.20 cores; '
                'last hook progress was 1240 seconds ago.',
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    controller.openSection(DashboardSection.alerts);
    await tester.pumpAndSettle();

    // Still burning matters more than how it started.
    expect(find.textContaining('2.10 cores'), findsOneWidget);
  });

  testWidgets('a helper that keeps no opening evidence still reads', (
    tester,
  ) async {
    await openRecovered(
      tester,
      incident: incidentJson(
        status: 'recovered',
        message: 'Memory pressure is normal.',
      ),
    );

    expect(find.textContaining('Memory pressure is normal.'), findsOneWidget);
  });

  /// The opening sentence is present tense about a single reading — «WindowServer
  /// держит 43% ядра без перерыва уже 15 мин» — and on an incident that is over
  /// every part of it misleads. What is known about the streak as a whole is the
  /// mark it stayed above and how long it lasted, and the wait the rule sat
  /// through before it spoke counts toward that.
  testWidgets('a finished streak says what it held above and for how long', (
    tester,
  ) async {
    helper.reply('describe_rules', _stuckProcessRules());
    await openRecovered(
      tester,
      incident: incidentJson(
        ruleId: 'stuck_process',
        status: 'recovered',
        openedAt: '2026-08-24T08:36:00.000Z',
        closedAt: '2026-08-24T08:46:00.000Z',
        openedReason: {
          'code': 'stuckProcessHolding',
          'program': 'WindowServer',
          'minutes': 15,
        },
        reason: {'code': 'processGone', 'program': 'WindowServer'},
        openedMeasurements: [
          {'subject': 'processCPU', 'unit': 'cores', 'number': 0.43},
        ],
      ),
    );

    expect(
      find.textContaining(
        'WindowServer held more than 25% of a core without a break for 25 min',
      ),
      findsOneWidget,
    );
    // The reading it opened with was one sample of a streak, and the streak is
    // what the card is now about.
    expect(find.textContaining('43%'), findsNothing);
  });

  /// The mark is today's (task 563): raised since, it was never the one this
  /// streak held above.
  testWidgets('a finished streak does not name a mark it never reached', (
    tester,
  ) async {
    helper.reply('describe_rules', _stuckProcessRules());
    await openRecovered(
      tester,
      incident: incidentJson(
        ruleId: 'stuck_process',
        status: 'recovered',
        openedAt: '2026-08-24T08:36:00.000Z',
        closedAt: '2026-08-24T08:46:00.000Z',
        openedReason: {
          'code': 'stuckProcessHolding',
          'program': 'WindowServer',
          'minutes': 15,
        },
        reason: {'code': 'processGone', 'program': 'WindowServer'},
        openedMeasurements: [
          {'subject': 'processCPU', 'unit': 'cores', 'number': 0.2},
        ],
      ),
    );

    expect(
      find.textContaining(
        'WindowServer kept the processor busy without a break for 25 min',
      ),
      findsOneWidget,
    );
  });

  /// The catalogue's own `hold` is the rule's fallback wait: `stuck_process`
  /// declares an hour there and waits fifteen minutes at the sensitivity it runs
  /// at, which it states as a `holdsFor` threshold. Reading the fallback put the
  /// start of the trouble three quarters of an hour before it happened.
  testWidgets('the wait counted is the one the rule is actually waiting', (
    tester,
  ) async {
    helper.reply('describe_rules', _stuckProcessRules());
    await openRecovered(
      tester,
      incident: incidentJson(
        ruleId: 'stuck_process',
        status: 'recovered',
        openedAt: '2026-08-24T08:36:00.000Z',
        closedAt: '2026-08-24T08:46:00.000Z',
        // No minutes on the reason, so the wait can only come from the rule.
        openedReason: {
          'code': 'stuckProcessHolding',
          'program': 'WindowServer',
        },
        reason: {'code': 'processGone', 'program': 'WindowServer'},
      ),
    );

    expect(find.textContaining('without a break for 25 min'), findsOneWidget);
    expect(find.textContaining('1 h 10 min'), findsNothing);
  });

  testWidgets('an alert explains itself with the numbers in force', (
    tester,
  ) async {
    helper.reply('describe_rules', {
      'rules': [
        {
          'id': 'suspected_agent_loop',
          'sensitivities': ['off', 'low', 'medium', 'high'],
          'sensitivity': 'medium',
          'hold_seconds': 300,
          'cooldown_seconds': 900,
          'thresholds': [
            {'role': 'opens', 'unit': 'cores', 'number': 1.0},
            {'role': 'staysOpen', 'unit': 'cores', 'number': 0.7},
            {'role': 'silence', 'unit': 'seconds', 'number': 600},
          ],
        },
      ],
    });
    await openRecovered(
      tester,
      incident: incidentJson(
        ruleId: 'suspected_agent_loop',
        status: 'recovered',
        message:
            'Agent is using 1.05 cores; '
            'last hook progress was 1 seconds ago.',
        openedMessage:
            'Agent is using 3.20 cores; '
            'last hook progress was 1240 seconds ago.',
      ),
    );

    await tester.tap(find.byTooltip('What this means'));
    await tester.pumpAndSettle();

    expect(find.text('Agent may be looping'), findsOneWidget);
    // The numbers come from the helper, at the setting actually in force.
    expect(find.textContaining('Opens at 100% of a core'), findsOneWidget);
    expect(
      find.textContaining('Stays open until 70% of a core'),
      findsOneWidget,
    );
    // And what this one opened with, which is the only thing that explains it.
    // Twice over: the recovered card behind the dialog shows it too.
    expect(find.textContaining('3.20 cores'), findsWidgets);
    // This rule holds for five minutes before opening, so the trouble started
    // five minutes before the alert did. Leaving the reader to work that out
    // from two numbers in different paragraphs is leaving it unsaid.
    expect(find.textContaining('had already been true since'), findsOneWidget);
  });

  /// The day of a reset is read by the clock the card's age is counted by.
  testWidgets('a limit running out says today for a reset of today', (
    tester,
  ) async {
    final until = DateTime.parse(fixedCapturedAt)
        .add(const Duration(minutes: 5));
    await openAlerts(
      tester,
      incident: incidentJson(
        ruleId: 'limit_low',
        message: '',
        reason: {
          'code': 'limitLow',
          'program': 'c1',
          'limit': 'five_hour',
          'until': until.millisecondsSinceEpoch / 1000,
        },
        measurements: [
          {'subject': 'limitUsed', 'unit': 'percentOfLimit', 'number': 100},
        ],
      ),
    );
    expect(
      find.textContaining(
        'c1: the five-hour limit is 100% used, resets today at',
      ),
      findsOneWidget,
    );
  });

  /// The rule about limits has no pause between two calls: each threshold
  /// calls once (task 446).
  testWidgets('a rule with no pause says that each threshold calls once', (
    tester,
  ) async {
    helper.reply('describe_rules', {
      'rules': [
        {
          'id': 'limit_low',
          'sensitivities': ['off', 'low', 'medium', 'high'],
          'sensitivity': 'medium',
          'hold_seconds': 0,
          'cooldown_seconds': 0,
          'thresholds': [
            {'role': 'opens', 'unit': 'percentOfLimit', 'number': 90},
          ],
        },
      ],
    });
    await openRecovered(
      tester,
      incident: incidentJson(ruleId: 'limit_low', status: 'recovered'),
    );

    await tester.tap(find.byTooltip('What this means'));
    await tester.pumpAndSettle();

    final words = lookupAppLocalizations(const Locale('en'));
    expect(find.text(words.ruleLimitLowTitle), findsOneWidget);
    expect(find.textContaining(words.explanationEachMarkOnce), findsOneWidget);
  });

  /// The dialog whose whole job is to explain used to invent the one fact it
  /// did not have: a level this build has no case for was printed as «medium»,
  /// and the thresholds under it belong to something else entirely.
  testWidgets(
    'an alert says a sensitivity this build cannot name as it stands',
    (tester) async {
      helper.reply('describe_rules', {
        'rules': [
          {
            'id': 'suspected_agent_loop',
            'sensitivities': ['off', 'low', 'medium', 'high'],
            'sensitivity': 'paranoid',
            'hold_seconds': 300,
            'cooldown_seconds': 900,
            'thresholds': [
              {'role': 'opens', 'unit': 'cores', 'number': 1.0},
            ],
          },
        ],
      });
      await openRecovered(
        tester,
        incident: incidentJson(
          ruleId: 'suspected_agent_loop',
          status: 'recovered',
          message: 'Agent is using 1.05 cores.',
          openedMessage: 'Agent is using 3.20 cores.',
        ),
      );

      await tester.tap(find.byTooltip('What this means'));
      await tester.pumpAndSettle();

      expect(find.textContaining('paranoid'), findsOneWidget);
      expect(find.textContaining('Medium'), findsNothing);
    },
  );

  testWidgets('an alert from a helper that cannot describe rules still opens', (
    tester,
  ) async {
    helper.refuse(
      'describe_rules',
      code: 'unknown_request',
      message: 'no such route',
    );
    await openRecovered(
      tester,
      // Named rather than defaulted: the fixture's default identifier is not one
      // of the rules that run, and this case is about a rule that is.
      incident: incidentJson(ruleId: 'memory_pressure', status: 'recovered'),
    );

    await tester.tap(find.byTooltip('What this means'));
    await tester.pumpAndSettle();

    // What the rule watches is this side's to say, so it is said anyway.
    expect(find.textContaining('kernel'), findsOneWidget);
    // Memory pressure opens on sight, so there is no earlier moment to name and
    // nothing is invented.
    expect(find.textContaining('had already been true since'), findsNothing);
    expect(find.textContaining('cannot say what fires it'), findsOneWidget);
  });

  testWidgets('an alert says its measurement in the units of its threshold', (
    tester,
  ) async {
    helper.reply('describe_rules', {
      'rules': [
        {
          'id': 'swap_growth',
          'sensitivities': ['off', 'low', 'medium', 'high'],
          'sensitivity': 'medium',
          'hold_seconds': 0,
          'cooldown_seconds': 900,
          'thresholds': [
            {'role': 'opens', 'unit': 'bytes', 'number': 1073741824},
          ],
        },
      ],
    });
    await openRecovered(
      tester,
      incident: incidentJson(
        ruleId: 'swap_growth',
        status: 'recovered',
        message: 'Swap grew by 0 B in five minutes.',
        openedMessage: 'Swap grew by 1.5 GB in five minutes.',
        openedMeasurements: [
          {'subject': 'swapGrowth', 'unit': 'bytes', 'number': 1610612736},
        ],
      ),
    );

    await tester.tap(find.byTooltip('What this means'));
    await tester.pumpAndSettle();

    // The complaint that started this: a threshold in gigabytes beside evidence
    // in raw bytes, with the reader left to divide. Both are said here by the
    // same code.
    expect(find.textContaining('Opens at 1.0 GB'), findsOneWidget);
    expect(
      find.textContaining('swap grew by 1.5 GB in five minutes'),
      findsOneWidget,
    );
  });

  testWidgets('an alert recorded before measurements still says what it said', (
    tester,
  ) async {
    await openRecovered(
      tester,
      incident: incidentJson(
        ruleId: 'memory_pressure',
        status: 'recovered',
        openedMessage: 'Memory pressure is critical.',
      ),
    );

    await tester.tap(find.byTooltip('What this means'));
    await tester.pumpAndSettle();

    // No facts to render and none invented: the sentence the helper wrote at the
    // time is all there is, and it is shown. Twice over, because the recovered
    // card behind the dialog shows its opening evidence too.
    expect(find.textContaining('Memory pressure is critical.'), findsWidgets);
  });

  // The sign of a critical one was another red than the status bar's, and
  // a warning's was a grey-blue (task 506 and its review).
  for (final (severity, sign, colour) in [
    ('critical', AgentSign.error, MetricChart.hotWords(Brightness.light)),
    ('warning', AgentSign.warning, MetricChart.warmWords(Brightness.light)),
  ]) {
    testWidgets('the sign of a $severity alert is the colour of the status '
        "bar's", (tester) async {
      await openAlerts(
        tester,
        incident: incidentJson(
          ruleId: 'memory_pressure',
          severity: severity,
          message: 'Memory pressure is high.',
        ),
      );

      final mark = find.byWidgetPredicate(
        (widget) =>
            widget is AgentMark && widget.sign == sign && widget.size == 24,
      );
      expect(Theme.of(tester.element(mark)).brightness, Brightness.light);
      expect(tester.widget<AgentMark>(mark).color, colour);
    });
  }

  testWidgets('an alert can be selected', (tester) async {
    await openAlerts(tester);

    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is SelectableText &&
            (widget.data ?? '').contains('1.05 cores'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('what an alert is measured against can be selected too', (
    tester,
  ) async {
    await openAlerts(tester);

    // The rule is half the reason to copy an alert at all: it is what names the
    // threshold the reader has to go and look up. By the name he reads it under,
    // not by the identifier it travels as — the panel is not the wire.
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is SelectableText &&
            (widget.data ?? '').contains('Agent may be looping'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('an alert copies as the two lines it is read as', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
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
    await openAlerts(tester);

    await tester.tap(find.byTooltip('Copy alert'));
    await tester.pumpAndSettle();

    final text = copied;
    expect(text, isNotNull);
    final lines = text!.split('\n');
    expect(lines, hasLength(2));
    expect(
      lines.first,
      'Agent is using 1.05 cores; last hook progress was 1 seconds ago.',
    );
    expect(lines.last, contains('Agent may be looping'));
    expect(lines.last, contains('Warning'));
  });

  testWidgets('an alert says it was copied', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await openAlerts(tester);

    await tester.tap(find.byTooltip('Copy alert'));
    await tester.pump();

    expect(find.text('Alert copied.'), findsOneWidget);
  });
}

/// A rule whose wait moves with its setting: an hour declared as the fallback,
/// fifteen minutes actually waited at the sensitivity it runs at.
Map<String, Object?> _stuckProcessRules() => {
  'rules': [
    {
      'id': 'stuck_process',
      'sensitivities': ['off', 'low', 'medium', 'high'],
      'sensitivity': 'high',
      'hold_seconds': 3600,
      'cooldown_seconds': 900,
      'thresholds': [
        {'role': 'opens', 'unit': 'cores', 'number': 0.25},
        {'role': 'holdsFor', 'unit': 'seconds', 'number': 900},
      ],
    },
  ],
};
