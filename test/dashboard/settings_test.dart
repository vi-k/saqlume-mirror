import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/app_controller.dart';
import 'package:saqlume/app/dashboard_section.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/claude_theme.dart';
import 'package:saqlume/core/ipc/helper_client.dart';
import 'package:saqlume/core/mcp/claude_mcp_registration.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/core/model/load_pause.dart';
import 'package:saqlume/core/model/settings.dart';
import 'package:saqlume/core/native/native_control.dart';
import 'package:saqlume/core/platform/linux_host.dart';
import 'package:saqlume/core/platform/places.dart';
import 'package:saqlume/core/platform/platform_keys.dart';
import 'package:saqlume/core/platform/system_parts.dart';
import 'package:saqlume/core/platform/window_memory_file.dart';
import 'package:saqlume/dashboard/desktop_controls.dart';
import 'package:saqlume/dashboard/settings/settings_page.dart';
import 'package:saqlume/launch/launch_controller.dart';
import 'package:saqlume/window/code_editors.dart';
import 'package:saqlume/window/window_controller.dart';

import '../support/centre_app.dart';
import '../support/fake_helper.dart';
import '../support/fake_launch_store.dart';
import '../support/fake_native_host.dart';
import '../support/hand_ticker.dart';
import '../support/list_memory.dart';
import '../support/snapshot_fixtures.dart';
import '../support/tracker_workflow_fixture.dart';
import '../support/window_app.dart';

void main() {
  late FakeHelper helper;
  late FakeNativeHost host;

  setUp(() {
    helper = FakeHelper();
    host = FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null)
      ..reply('unregisterHelper', 'not_registered')
      ..reply('trashLocalData', null)
      ..reply('describeRemoval', {
        'app': '/Applications/saqlume.app',
        'folders': [
          for (final folder in [
            'Application Support/Saqlume',
            'Logs/Saqlume',
            'Caches/com.saqlume.Saqlume.helper',
          ])
            '${Platform.environment['HOME']}/Library/$folder',
        ],
      })
      ..reply('trashApp', null)
      ..reply('setMainAppLoginEnabled', 'not_registered')
      ..reply('selectInFinder', true)
      ..reply('quit', null);
  });

  Future<AppController> openSettings(
    WidgetTester tester, {
    Map<String, Object?>? settings,
    Map<String, Object?>? telegram,
    List<Map<String, Object?>> agents = const [],
    Map<String, Object?>? sleep,
    Size size = const Size(1400, 1400),
    LaunchController? launches,
    ClaudeThemeShelf? claudeThemes,
    ClaudeMcpRegistration? claudeMcp,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      ticker: noTicker,
      claudeThemes: claudeThemes,
      claudeMcp: claudeMcp,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      CentreApp(controller: controller, launches: launches),
    );
    await tester.pumpAndSettle();
    helper.publish(
      snapshotJson(
        settings: settings,
        telegram: telegram,
        agents: agents,
        sleep: sleep,
      ),
    );
    await tester.pumpAndSettle();
    controller.openSection(DashboardSection.settings);
    await tester.pumpAndSettle();
    return controller;
  }

  /// The settings page is longer than any window, so a control near the end
  /// has to be scrolled to before it can be used.
  Future<void> reveal(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      240,
      // Text fields carry scrollables of their own, so the page's own column
      // is named by position rather than by type alone.
      scrollable: find
          .descendant(
            of: find.byType(SingleChildScrollView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    // Away from the edges: a step may leave it half under the top, and the
    // text typed into it then scrolls the page to show it whole; a press
    // during that scroll is lost.
    await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
    await tester.pumpAndSettle();
  }

  Map<String, Object?> payloadOf(String type) =>
      helper.requests.lastWhere((request) => request.type == type).payload;

  /// The page asks a dozen questions, and the order they are asked in is the
  /// only thing that keeps it from reading as a heap. The language first, by
  /// the owner's word: it changes every other word on the page. Then the switch
  /// that decides whether anything happens at all, then what it decides on,
  /// then what saqlume does to the machine; then how it looks and where it
  /// reports; then the machinery underneath; and last the two things that touch
  /// the installation itself.
  testWidgets('the sections stand in the order the questions are asked', (
    tester,
  ) async {
    await openSettings(tester);

    // The group headings stand in the list too: they are what makes the page
    // read as five things, and a heading that drifted away from the run it
    // names would be worse than none.
    const expected = [
      'Language',
      'What saqlume does',
      'Monitoring',
      'Alerts',
      'Stay awake',
      'Launch',
      'Code editor',
      'How it shows itself',
      'Appearance',
      'Chart rows',
      'Agent tags',
      'Telegram',
      'The machinery',
      'Helper service',
      'Agent hooks',
      'This copy',
      'Updates',
      'Diagnostics',
      'Remove saqlume',
    ];
    // Down the page, not across the rail: «Alerts» is a section here and a
    // destination there.
    final tops = [
      for (final title in expected)
        tester
            .getTopLeft(
              find
                  .descendant(
                    of: find.byKey(DashboardSection.settings.key),
                    matching: find.text(title),
                  )
                  .first,
            )
            .dy,
    ];

    expect(tops, equals([...tops]..sort()));
  });

  /// The control stands beside the words now, and a control has a width of its
  /// own: a three-way choice shows an ellipsis where a choice should be rather
  /// than shrinking. So the words are what gives way, and this holds the width
  /// at which they have to — the owner's own window is 800 wide, and he can
  /// make it narrower.
  testWidgets('the page fits a window narrower than the owner\'s', (
    tester,
  ) async {
    await openSettings(tester, size: const Size(620, 1400));

    expect(tester.takeException(), isNull);
    expect(find.text('Appearance'), findsOneWidget);
  });

  /// A switch stands beside its words; anything wider does not.
  ///
  /// A `Row` gives a child that is not flexible all the width it asks for and
  /// hands the words what is left — so a three-way choice put there came out
  /// with the sentence in a column six letters wide and the choice over the
  /// edge, which is what the owner saw. A switch asks for fifty pixels and
  /// leaves the rest.
  testWidgets('the switch stands beside its words and the choices do not', (
    tester,
  ) async {
    await openSettings(tester);

    final monitoring = tester.getTopLeft(find.text('Monitoring'));
    final switchTop = tester.getTopLeft(
      find.byKey(const Key('setting-monitoring')),
    );
    expect(switchTop.dx, greaterThan(monitoring.dx));
    expect(
      switchTop.dy,
      lessThan(monitoring.dy + 40),
      reason: 'the switch dropped to a line of its own',
    );

    final theme = tester.getTopLeft(find.text('Appearance'));
    final choices = tester.getTopLeft(find.byType(DesktopSegments<AppTheme>));
    expect(
      choices.dy,
      greaterThan(theme.dy + 20),
      reason: 'a three-way choice beside the words squeezes them to nothing',
    );
    expect(
      tester.getSize(find.byType(DesktopSegments<AppTheme>)).width,
      greaterThan(180),
      reason: 'desktop choices must remain readable below the description',
    );
  });

  testWidgets('sends the one setting that changes', (tester) async {
    await openSettings(tester);

    await tester.tap(find.byKey(const Key('setting-monitoring')));
    await tester.pumpAndSettle();
    expect(payloadOf('change_setting'), {
      'key': 'agents.watch',
      'value': false,
    });

    await tester.tap(find.text('Keep awake'));
    await tester.pumpAndSettle();
    expect(payloadOf('change_setting'), {
      'key': 'sleep.prevent',
      'value': 'always',
    });
  });

  /// Its own consent rather than a wider reading of the mode above: not sleeping
  /// with the lid up is a screen left burning, and not sleeping with it shut is a
  /// Mac warming up in a bag. A switch flipped under the first promise never
  /// agreed to the second.
  testWidgets('the lid says the charge it is let go at, as it changes', (
    tester,
  ) async {
    await openSettings(tester);
    await reveal(tester, find.byKey(const Key('setting-lid-hold')));
    expect(find.textContaining('20%'), findsOneWidget);
    helper.publish(
      snapshotJson(helperValues: {'sleep.lid_release_charge': 35}),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('35%'), findsOneWidget);
    expect(find.textContaining('20%'), findsNothing);
  });

  testWidgets('carries the closed-lid choice to the helper', (tester) async {
    await openSettings(tester);
    await reveal(tester, find.byKey(const Key('setting-lid-hold')));

    await tester.tap(find.byKey(const Key('setting-lid-hold')));
    await tester.pumpAndSettle();

    expect(payloadOf('change_setting'), {
      'key': 'sleep.with_lid_closed',
      'value': true,
    });
  });

  /// What a run for while the owner is away does once they are back (task
  /// 152): the lowered run until they choose.
  testWidgets('carries the way of a return to the helper', (tester) async {
    await openSettings(tester);
    final group = find.byType(RadioGroup<AwayReturn>);
    await reveal(tester, group);
    expect(
      tester.widget<RadioGroup<AwayReturn>>(group).groupValue,
      AwayReturn.lower,
    );

    await reveal(tester, find.byKey(const Key('setting-away-return-pause')));
    await tester.tap(find.byKey(const Key('setting-away-return-pause')));
    await tester.pumpAndSettle();

    expect(payloadOf('change_setting'), {
      'key': 'runs.when_owner_returns',
      'value': 'pause',
    });
  });

  /// On what a session defers a task (task 665): by itself until they choose.
  testWidgets('carries on what a session defers to the helper', (tester) async {
    await openSettings(tester);
    final group = find.byType(RadioGroup<TrackerDeferPolicy>);
    await reveal(tester, group);
    expect(
      tester.widget<RadioGroup<TrackerDeferPolicy>>(group).groupValue,
      TrackerDeferPolicy.itself,
    );

    await reveal(tester, find.byKey(const Key('setting-defer-order')));
    await tester.tap(find.byKey(const Key('setting-defer-order')));
    await tester.pumpAndSettle();

    expect(payloadOf('change_setting'), {
      'key': 'agents.defer_tasks',
      'value': 'order',
    });
  });

  /// The clock is the only guard that keeps working when the readings the other
  /// two depend on go quiet, so it has to be reachable and it has to carry.
  testWidgets('carries the closed-lid time limit to the helper', (
    tester,
  ) async {
    await openSettings(tester, settings: settingsJson(lidHoldEnabled: true));
    await reveal(tester, find.byKey(const Key('setting-lid-hold-limit')));

    // Scoped: the repeat interval below offers an hour too, and an unscoped
    // finder would be ambiguous the day someone reorders the page.
    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('setting-lid-hold-limit')),
        matching: find.text('1 h'),
      ),
    );
    await tester.pumpAndSettle();

    expect(payloadOf('change_setting'), {
      'key': 'sleep.lid_limit',
      'value': 60,
    });
  });

  /// A limit under a hold nobody asked for would be a control for nothing.
  testWidgets('offers no time limit while the lid is not held', (tester) async {
    await openSettings(tester, settings: settingsJson(lidHoldEnabled: false));

    expect(find.byKey(const Key('setting-lid-hold-limit')), findsNothing);
  });

  /// With sleep never prevented there is nothing for the lid to be subordinate
  /// to, and a switch that could be moved there would promise something the mode
  /// above has already refused.
  testWidgets('offers no closed-lid hold when sleep is never prevented', (
    tester,
  ) async {
    await openSettings(tester, settings: settingsJson(sleepMode: 'off'));
    await reveal(tester, find.byKey(const Key('setting-lid-hold')));

    final tile = tester.widget<DesktopSwitchTile>(
      find.byKey(const Key('setting-lid-hold')),
    );
    expect(tile.onChanged, isNull);
  });

  /// Task 421: the helper holds no lid on Linux yet, so neither the switch
  /// nor its limit stands there — not even for a hold a setting brought from
  /// the Mac asks for. The modes of sleep stay.
  testWidgets('on Linux Settings offer no closed-lid hold, even one brought '
      'from the Mac', (tester) async {
    debugKeysSystem = PlacesSystem.linux;
    addTearDown(() => debugKeysSystem = null);
    await openSettings(tester, settings: settingsJson(lidHoldEnabled: true));

    expect(find.byKey(const Key('setting-lid-hold')), findsNothing);
    expect(find.byKey(const Key('setting-lid-hold-limit')), findsNothing);
    expect(find.text('Keep awake'), findsOneWidget);
    expect(find.text('Sleep allowed'), findsOneWidget);
  });

  /// Task 113: a laptop under Plasma, where the helper found a lid to hold,
  /// has the switch and its limit, said in the laptop's words and with the
  /// price: no sleep key while the lid is held.
  testWidgets('on Linux Settings offer the closed-lid hold where there is a '
      'lid', (tester) async {
    debugKeysSystem = PlacesSystem.linux;
    addTearDown(() => debugKeysSystem = null);
    addTearDown(() => lidPresentOnLinux = null);
    await openSettings(
      tester,
      settings: settingsJson(lidHoldEnabled: true),
      sleep: sleepStateJson(lidPresent: true),
    );
    await reveal(tester, find.byKey(const Key('setting-lid-hold')));

    expect(find.byKey(const Key('setting-lid-hold')), findsOneWidget);
    expect(find.byKey(const Key('setting-lid-hold-limit')), findsOneWidget);
    expect(
      find.textContaining('as Plasma\'s power settings for a closed lid say'),
      findsOneWidget,
    );
    expect(find.textContaining('the Mac'), findsNothing);
  });

  /// The choice has to reach the helper, because the helper is what writes the
  /// sentence. Nothing in the panel changes yet, and the section says so.
  testWidgets('carries the chosen language to the helper', (tester) async {
    await openSettings(tester);
    await reveal(tester, find.text('Русский'));

    await tester.tap(find.text('Русский'));
    await tester.pumpAndSettle();

    expect(payloadOf('change_setting'), {'key': 'app.language', 'value': 'ru'});
  });

  /// The owner's own settings still name Kazakh: it shipped from 2026-09-07
  /// until he had it taken out on 2026-09-24, so the file on his disk is older
  /// than this build. A word the panel has no case for reads as «the machine
  /// chooses», which is the choice he would have had without it, and the helper
  /// beside it reads the same word the same way.
  testWidgets('a language this build no longer has reads as system', (
    tester,
  ) async {
    await openSettings(tester, settings: settingsJson(language: 'kk'));

    final segments = tester.widget<DesktopSegments<AppLanguage>>(
      find.byType(DesktopSegments<AppLanguage>),
    );
    expect(segments.selected, {AppLanguage.system});
    expect(find.text('Қазақша'), findsNothing);
  });

  /// The owner said updates were useful and nobody ever asked him how often. The
  /// control is the answer; zero is a real answer too, and it silences repeats
  /// without silencing an incident opening or ending.
  testWidgets('carries the chosen repeat interval to the helper', (
    tester,
  ) async {
    await openSettings(tester);
    await reveal(tester, find.text('5 min'));

    await tester.tap(find.text('5 min'));
    await tester.pumpAndSettle();

    expect(payloadOf('change_setting'), {
      'key': 'telegram.repeat_every',
      'value': 5,
    });
  });

  testWidgets('offers turning repeats off entirely', (tester) async {
    await openSettings(tester);
    await reveal(tester, find.text('never'));

    await tester.tap(find.text('never'));
    await tester.pumpAndSettle();

    expect(payloadOf('change_setting'), {
      'key': 'telegram.repeat_every',
      'value': 0,
    });
  });

  /// The owner said white hits the eyes and the rest of his windows are dark.
  /// Both windows are painted from this one setting, which is why it travels with
  /// the settings rather than living in the application's own defaults.
  testWidgets('carries the chosen theme to the helper', (tester) async {
    await openSettings(tester);
    await reveal(tester, find.text('Dark'));

    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();

    expect(payloadOf('change_setting'), {'key': 'app.theme', 'value': 'dark'});
  });

  testWidgets('sleep modes fit the narrow window with Russian labels', (
    tester,
  ) async {
    await openSettings(tester, size: const Size(620, 900));
    helper.publish(snapshotJson(settings: settingsJson(language: 'ru')));
    await tester.pumpAndSettle();
    final modes = find.byType(DesktopSegments<SleepMode>);
    await reveal(tester, modes);
    expect(tester.takeException(), isNull);
    for (final label in [
      'Не спать, пока агенты работают',
      'Не спать',
      'Можно спать',
    ]) {
      expect(
        find.descendant(of: modes, matching: find.text(label)),
        findsOneWidget,
      );
    }
    expect(tester.getRect(modes).right, lessThan(620));
  });

  /// The long mode wrapped in a window that had room for all three on one
  /// line: each label was held to a third of the row, and the short ones left
  /// most of theirs empty.
  testWidgets('a long sleep mode takes the room the short ones leave', (
    tester,
  ) async {
    await openSettings(tester, size: const Size(1000, 900));
    helper.publish(snapshotJson(settings: settingsJson(language: 'ru')));
    await tester.pumpAndSettle();
    final modes = find.byType(DesktopSegments<SleepMode>);
    await reveal(tester, modes);
    Finder label(String text) =>
        find.descendant(of: modes, matching: find.text(text));
    expect(
      tester.getSize(label('Не спать, пока агенты работают')).height,
      tester.getSize(label('Можно спать')).height,
      reason: 'the long label broke onto a second line',
    );
  });

  testWidgets('registering shows it is working and refuses a second press', (
    tester,
  ) async {
    await openSettings(tester);
    await reveal(tester, find.text('Register helper'));

    await tester.tap(find.text('Register helper'));
    await tester.pump();

    // Half a minute of nothing on screen invites a second press onto a cycle
    // that is already running.
    expect(find.byType(CircularProgressIndicator), findsWidgets);
    expect(find.text('Registering…'), findsOneWidget);
    final register = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Registering…'),
    );
    expect(register.onPressed, isNull);
    final unregister = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'Unregister helper'),
    );
    expect(unregister.onPressed, isNull, reason: 'both halves of one cycle');

    await tester.pumpAndSettle();
  });

  /// The panel's row saying the hooks need repair opens this page there,
  /// rather than at its top: the card is far below the first window of it.
  testWidgets('opened at the hooks, the page scrolls to them', (tester) async {
    final controller = await openSettings(tester);
    final heading = find.text('Agent hooks');
    expect(
      tester.getRect(heading).top,
      greaterThan(1400),
      reason: 'below the window, or the case says nothing',
    );

    controller.openSection(
      DashboardSection.settings,
      anchor: DashboardAnchor.hooks,
    );
    await tester.pumpAndSettle();

    expect(tester.getRect(heading).top, inInclusiveRange(0, 1400));
    expect(controller.anchor, isNull, reason: 'shown once, then given up');
  });

  /// The status bar's plug opens this page at the helper's card: in a short
  /// window it is screens below the first.
  testWidgets('opened at the helper, the page scrolls to it', (tester) async {
    final controller = await openSettings(tester, size: const Size(1400, 300));
    final heading = find.text('Helper service');
    expect(
      tester.getRect(heading).top,
      greaterThan(300),
      reason: 'below the window, or the case says nothing',
    );

    controller.openSection(
      DashboardSection.settings,
      anchor: DashboardAnchor.helper,
    );
    await tester.pumpAndSettle();

    expect(tester.getRect(heading).top, inInclusiveRange(0, 300));
    expect(controller.anchor, isNull, reason: 'shown once, then given up');
  });

  /// The anchor of the «Launch» card: the card is the last of its group, a
  /// screen down the page.
  testWidgets('opened at launch, the page scrolls to it', (tester) async {
    final controller = await openSettings(tester, size: const Size(1400, 300));
    final title = find.descendant(
      of: find.byKey(DashboardSection.settings.key),
      matching: find.text('Launch'),
    );
    expect(
      tester.getRect(title).top,
      greaterThan(300),
      reason: 'below the window, or the case says nothing',
    );

    controller.openSection(
      DashboardSection.settings,
      anchor: DashboardAnchor.launch,
    );
    await tester.pumpAndSettle();

    expect(tester.getRect(title).top, inInclusiveRange(0, 300));
    expect(controller.anchor, isNull, reason: 'shown once, then given up');
  });

  /// «внутри одной папки уже можно создать свой пользовательский раздел»: the
  /// panel moves sessions into them, and this card is where they are made,
  /// named and taken away.
  group('the owner\'s agent sections', () {
    final sessions = [
      agentSessionJson(id: 'a', name: 'QR', cwd: '~/d/tez', cwdBasename: 'tez'),
      agentSessionJson(id: 'k', name: 'kj', cwd: '~/d/my', cwdBasename: 'my'),
    ];
    final regress = agentSectionJson('s1', folder: '~/d/tez', name: 'регресс');
    final name = find.byKey(const Key('agent-section-name'));
    final create = find.byKey(const Key('agent-section-create'));

    Future<void> chooseFolder(WidgetTester tester, String folder) async {
      await tester.tap(find.byKey(const Key('agent-section-folder')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(folder).last);
      await tester.pumpAndSettle();
    }

    testWidgets('makes a section in the folder he chose', (tester) async {
      helper.reply('set_agent_section', {});
      await openSettings(tester, agents: sessions);
      await reveal(tester, name);

      await chooseFolder(tester, '~/d/tez');
      await tester.enterText(name, 'регресс');
      await tester.pump();
      await tester.tap(create);
      await tester.pumpAndSettle();

      final sent = payloadOf('set_agent_section');
      expect(sent['id'], matches(RegExp(r'^s[0-9a-f]+$')));
      expect(sent['folder'], '~/d/tez');
      expect(sent['name'], 'регресс');
      expect(
        helper.requests.where((r) => r.type == 'set_session_section'),
        isEmpty,
      );
    });

    testWidgets('a second press while the helper makes it makes nothing more', (
      tester,
    ) async {
      helper
        ..reply('set_agent_section', {})
        ..hold('set_agent_section');
      await openSettings(tester, agents: sessions);
      await reveal(tester, name);
      await chooseFolder(tester, '~/d/tez');
      await tester.enterText(name, 'регресс');
      await tester.pump();

      await tester.tap(create);
      await tester.pump();
      await tester.tap(create, warnIfMissed: false);
      await tester.pump();
      helper.letGo('set_agent_section');
      await tester.pumpAndSettle();

      expect(
        helper.requests.where((r) => r.type == 'set_agent_section'),
        hasLength(1),
      );
    });

    testWidgets('the section stands in the list before the helper answers', (
      tester,
    ) async {
      helper
        ..reply('set_agent_section', {})
        ..hold('set_agent_section');
      await openSettings(tester, agents: sessions);
      await reveal(tester, name);
      await chooseFolder(tester, '~/d/tez');
      await tester.enterText(name, 'регресс');
      await tester.pump();

      await tester.tap(create);
      await tester.pump();

      expect(tester.widget<TextField>(name).controller!.text, isEmpty);
      expect(find.byKey(const Key('agent-section-delete-s1')), findsNothing);
      expect(find.text('регресс'), findsOneWidget);

      helper.letGo('set_agent_section');
      await tester.pumpAndSettle();
      expect(find.text('регресс'), findsOneWidget);
    });

    testWidgets('a refused section gives the name back', (tester) async {
      helper
        ..refuse(
          'set_agent_section',
          code: 'agent_sections_full',
          message: 'No room for another section.',
        )
        ..hold('set_agent_section');
      await openSettings(tester, agents: sessions);
      await reveal(tester, name);
      await chooseFolder(tester, '~/d/tez');
      await tester.enterText(name, 'регресс');
      await tester.pump();

      await tester.tap(create);
      await tester.pump();
      expect(tester.widget<TextField>(name).controller!.text, isEmpty);

      helper.letGo('set_agent_section');
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(name).controller!.text, 'регресс');
      expect(find.text('регресс'), findsOneWidget, reason: 'in the field');
    });

    testWidgets('a section renamed or deleted changes before the helper '
        'answers', (tester) async {
      helper
        ..reply('set_agent_section', {})
        ..hold('set_agent_section');
      await openSettings(
        tester,
        agents: sessions,
        settings: settingsJson(agentSections: [regress]),
      );
      final rename = find.byKey(const Key('agent-section-rename-s1'));
      await reveal(tester, rename);

      await tester.tap(rename);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('agent-section-rename-field')),
        'релиз',
      );
      await tester.pump();
      await tester.tap(find.text('Save'));
      // The dialog goes in its own time; the list behind it is the case.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('релиз'), findsOneWidget);
      expect(find.text('регресс'), findsNothing);

      await tester.tap(find.byKey(const Key('agent-section-delete-s1')));
      await tester.pump();
      expect(find.byKey(const Key('agent-section-delete-s1')), findsNothing);

      helper.letGo('set_agent_section');
      await tester.pumpAndSettle();
    });

    testWidgets('the create button waits for a name not taken in the folder', (
      tester,
    ) async {
      await openSettings(
        tester,
        agents: sessions,
        settings: settingsJson(agentSections: [regress]),
      );
      await reveal(tester, name);
      await chooseFolder(tester, '~/d/tez');
      bool enabled() => tester.widget<FilledButton>(create).onPressed != null;

      expect(enabled(), isFalse, reason: 'no name yet');
      await tester.enterText(name, ' регресс ');
      await tester.pump();
      expect(enabled(), isFalse, reason: 'taken in this folder');
      await tester.enterText(name, 'спринт');
      await tester.pump();
      expect(enabled(), isTrue);
      await chooseFolder(tester, '~/d/my');
      await tester.enterText(name, 'регресс');
      await tester.pump();
      expect(enabled(), isTrue, reason: 'another folder');
    });

    testWidgets('opened from the panel, a new section takes the session with '
        'it', (tester) async {
      helper
        ..reply('set_agent_section', {})
        ..reply('set_session_section', {});
      final controller = await openSettings(tester, agents: sessions);

      controller.openSection(
        DashboardSection.settings,
        anchor: DashboardAnchor.agentSections,
        folder: '~/d/tez',
        session: 'a',
      );
      await tester.pumpAndSettle();

      expect(controller.anchor, isNull, reason: 'shown once, then given up');
      expect(tester.getRect(name).top, inInclusiveRange(0, 1400));
      expect(
        find.descendant(
          of: find.byKey(const Key('agent-section-folder')),
          matching: find.text('~/d/tez'),
        ),
        findsOneWidget,
      );
      expect(find.text('QR will get the new tag'), findsOneWidget);

      await tester.enterText(name, 'регресс');
      await tester.pump();
      await tester.tap(create);
      await tester.pumpAndSettle();

      final made = payloadOf('set_agent_section');
      expect(made['folder'], '~/d/tez');
      final asked = helper.requests.map((r) => r.type).toList();
      expect(
        asked.indexOf('set_session_section'),
        greaterThan(asked.indexOf('set_agent_section')),
      );
      expect(payloadOf('set_session_section'), {
        'session_id': 'a',
        'section_id': made['id'],
      });
      expect(controller.sectionAsk, isNull);
      expect(find.text('QR will get the new tag'), findsNothing);
    });

    testWidgets('a second press for the same session is taken in again', (
      tester,
    ) async {
      final controller = await openSettings(tester, agents: sessions);
      void ask() => controller.openSection(
        DashboardSection.settings,
        anchor: DashboardAnchor.agentSections,
        folder: '~/d/tez',
        session: 'a',
      );
      Finder chosen(String folder) => find.descendant(
        of: find.byKey(const Key('agent-section-folder')),
        matching: find.text(folder),
      );
      bool typing() => tester.widget<TextField>(name).focusNode!.hasFocus;

      ask();
      await tester.pumpAndSettle();
      expect(typing(), isTrue);
      // The same press once more, with nothing done in between: the name
      // field again, though the ask is the same as before.
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      ask();
      await tester.pumpAndSettle();
      expect(typing(), isTrue, reason: 'the second press goes to the name');

      // He changes his mind and the ask goes; then presses it again.
      await chooseFolder(tester, '~/d/my');
      expect(controller.sectionAsk, isNull);
      expect(chosen('~/d/my'), findsOneWidget);
      ask();
      await tester.pumpAndSettle();

      expect(chosen('~/d/tez'), findsOneWidget);
      expect(find.text('QR will get the new tag'), findsOneWidget);
    });

    testWidgets('renames and deletes a section', (tester) async {
      helper.reply('set_agent_section', {});
      await openSettings(
        tester,
        agents: sessions,
        settings: settingsJson(agentSections: [regress]),
      );
      final rename = find.byKey(const Key('agent-section-rename-s1'));
      await reveal(tester, rename);
      expect(find.text('регресс'), findsOneWidget);

      await tester.tap(rename);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('agent-section-rename-field')),
        'срочные',
      );
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(payloadOf('set_agent_section'), {
        'id': 's1',
        'folder': '~/d/tez',
        'name': 'срочные',
      });

      await tester.tap(find.byKey(const Key('agent-section-delete-s1')));
      await tester.pumpAndSettle();

      expect(payloadOf('set_agent_section'), {'id': 's1', 'name': null});
      expect(
        helper.requests.where((r) => r.type == 'set_panel_fold'),
        isEmpty,
        reason: 'it was not hidden, and there is nothing to forget',
      );
    });

    /// A section he hid in the panel is kept among the folds under a name of
    /// the panel's own. The helper forgets the section's fold and its place in
    /// his order with the section, and does not know this third name.
    testWidgets('deleting a section he hid forgets that it was hidden', (
      tester,
    ) async {
      helper
        ..reply('set_agent_section', {})
        ..reply('set_panel_fold', {});
      await openSettings(
        tester,
        agents: sessions,
        settings: settingsJson(
          agentSections: [regress],
          compactFolded: [
            'agents_hidden:agents_section:s1',
            'agents_hidden:agents_section:s2',
          ],
        ),
      );
      final delete = find.byKey(const Key('agent-section-delete-s1'));
      await reveal(tester, delete);

      await tester.tap(delete);
      await tester.pumpAndSettle();

      expect(payloadOf('set_agent_section'), {'id': 's1', 'name': null});
      expect(
        [
          for (final request in helper.requests)
            if (request.type == 'set_panel_fold') request.payload,
        ],
        [
          {'name': 'agents_hidden:agents_section:s1', 'folded': false},
        ],
      );
    });

    /// The name stays with a section that stays: a deletion the helper
    /// refused has changed nothing, and he hid it for a reason.
    testWidgets('a section the helper did not delete stays hidden', (
      tester,
    ) async {
      helper
        ..refuse(
          'set_agent_section',
          code: 'agent_section_unknown',
          message: 'no such section',
        )
        ..reply('set_panel_fold', {});
      await openSettings(
        tester,
        agents: sessions,
        settings: settingsJson(
          agentSections: [regress],
          compactFolded: ['agents_hidden:agents_section:s1'],
        ),
      );
      final delete = find.byKey(const Key('agent-section-delete-s1'));
      await reveal(tester, delete);

      await tester.tap(delete);
      await tester.pumpAndSettle();

      expect(payloadOf('set_agent_section'), {'id': 's1', 'name': null});
      expect(helper.requests.where((r) => r.type == 'set_panel_fold'), isEmpty);
    });
  });

  testWidgets('a hook press turns until the helper answers', (tester) async {
    helper
      ..reply('install_hook', const {'vendor': 'codex'})
      ..reply('remove_hook', const {'vendor': 'agy'})
      ..hold('install_hook')
      ..hold('remove_hook');
    await openSettings(tester);
    await reveal(tester, find.text('Agent hooks'));
    final install = find.widgetWithText(FilledButton, 'Install').first;
    final remove = find.widgetWithText(TextButton, 'Remove').last;
    Finder turning(Finder button) => find.descendant(
      of: button,
      matching: find.byType(CircularProgressIndicator),
    );

    await tester.tap(install);
    await tester.tap(remove);
    await tester.pump();

    expect(turning(install), findsOneWidget);
    expect(tester.widget<FilledButton>(install).onPressed, isNull);
    expect(turning(remove), findsOneWidget);
    expect(tester.widget<TextButton>(remove).onPressed, isNull);
    expect(
      turning(find.widgetWithText(FilledButton, 'Install').at(1)),
      findsNothing,
      reason: 'another agent waits on nothing',
    );

    helper
      ..letGo('install_hook')
      ..letGo('remove_hook');
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(payloadOf('install_hook'), {'vendor': 'codex'});
    expect(payloadOf('remove_hook'), {'vendor': 'agy'});
  });

  testWidgets('opening at login turns until macOS answers', (tester) async {
    host
      ..reply('setMainAppLoginEnabled', 'enabled')
      ..hold('setMainAppLoginEnabled');
    await openSettings(tester);
    final open = find.widgetWithText(OutlinedButton, 'Open at login');
    await reveal(tester, open);

    await tester.tap(open);
    await tester.pump();

    expect(
      find.descendant(
        of: open,
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );
    expect(tester.widget<OutlinedButton>(open).onPressed, isNull);

    host.letGo('setMainAppLoginEnabled');
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(
      find.widgetWithText(OutlinedButton, 'Do not open at login'),
      findsOneWidget,
    );
  });

  testWidgets('installs and removes a hook for the vendor it names', (
    tester,
  ) async {
    await openSettings(tester);

    // Scrolled to by the heading rather than by the buttons: the page grew a
    // section above them and a list only builds what is near the window, but
    // there is one of each button per agent and scrolling needs one thing to
    // aim at. First and last are the first and last agent of the three.
    await reveal(tester, find.text('Agent hooks'));
    await tester.tap(find.widgetWithText(FilledButton, 'Install').first);
    await tester.pumpAndSettle();
    expect(payloadOf('install_hook'), {'vendor': 'codex'});

    await tester.tap(find.widgetWithText(TextButton, 'Remove').last);
    await tester.pumpAndSettle();
    expect(payloadOf('remove_hook'), {'vendor': 'agy'});
  });

  /// The rows follow the helper's answer rather than the vendors this build
  /// knows: an agent it says nothing about — because this helper installs no
  /// hook for it — gets no row, instead of one saying «Not installed» beside a
  /// press that would refuse.
  testWidgets('the rows are the vendors the helper named', (tester) async {
    helper.reply('describe_hooks', {
      'hooks': [
        {
          'vendor': 'claude',
          'state': 'ready',
          'config_path': '/Users/owner/.claude/settings.json',
        },
      ],
    });
    await openSettings(tester);

    await reveal(tester, find.text('Agent hooks'));

    expect(find.text('Claude'), findsOneWidget);
    expect(find.text('Codex'), findsNothing);
    expect(find.text('Antigravity'), findsNothing);
  });

  /// The helper reads the configuration now, so the row says what it found and
  /// offers the press that fits. Both buttons at once was the old answer to not
  /// knowing, and it made «Repair» a word the panel could not stand behind.
  testWidgets('a hook that is in place offers its removal and nothing else', (
    tester,
  ) async {
    helper.reply('describe_hooks', {
      'hooks': [
        {
          'vendor': 'codex',
          'state': 'ready',
          'config_path': '/Users/owner/.codex/hooks.json',
        },
        {
          'vendor': 'claude',
          'state': 'absent',
          'config_path': '/Users/owner/.claude/settings.json',
        },
      ],
    });
    await openSettings(tester);

    await reveal(tester, find.text('Agent hooks'));

    expect(find.text('Installed'), findsOneWidget);
    expect(find.text('Not installed'), findsOneWidget);
    expect(find.text('Install'), findsOneWidget, reason: 'the absent one only');
    expect(find.text('Repair'), findsNothing);
    expect(
      find.text('Remove'),
      findsOneWidget,
      reason: 'the standing one only',
    );
  });

  /// One press installs the hook and Saqlume's MCP server beside it, so the
  /// row says both halves, and offers the press again when the server alone
  /// is missing. An agent that gets no server says nothing about one.
  testWidgets('the hooks card shows the server state', (tester) async {
    helper.reply('describe_hooks', {
      'hooks': [
        {
          'vendor': 'codex',
          'state': 'ready',
          'config_path': '/Users/owner/.codex/hooks.json',
          'mcp': 'installed',
        },
        {
          'vendor': 'claude',
          'state': 'ready',
          'config_path': '/Users/owner/.claude/settings.json',
          'mcp': 'missing',
        },
        {
          'vendor': 'agy',
          'state': 'ready',
          'config_path': '/Users/owner/.gemini/config/hooks.json',
          'mcp': 'unsupported',
        },
      ],
    });
    await openSettings(tester);

    await reveal(tester, find.text('Agent hooks'));

    expect(find.text('MCP server installed'), findsOneWidget);
    expect(find.text('MCP server not installed'), findsOneWidget);
    expect(
      find.text('Install'),
      findsOneWidget,
      reason: 'the server Claude lacks',
    );
    expect(find.text('Installed'), findsNWidgets(3));
  });

  /// The first launch writes the hooks of Claude Code on a Mac with codex
  /// alone, and the row read «Installed», with a press for the MCP server
  /// that could only fail: `docs/backlog.md`, «Машина с codex и без claude».
  testWidgets('the row of an agent not on this Mac says so and offers only '
      'the removal of what stands', (tester) async {
    helper.reply('describe_hooks', {
      'hooks': [
        {
          'vendor': 'codex',
          'state': 'ready',
          'config_path': '/Users/owner/.codex/hooks.json',
          'mcp': 'installed',
        },
        {
          'vendor': 'claude',
          'state': 'ready',
          'config_path': '/Users/owner/.claude/settings.json',
          'mcp': 'missing',
        },
      ],
    });
    final launches = LaunchController(
      store: FakeLaunchStore(),
      home: '/Users/owner',
      listHome: () async => const [],
      folderExists: (_) => true,
      missing: () async => const [AgentVendor.claude],
    );
    addTearDown(launches.dispose);
    await openSettings(tester, launches: launches);

    await reveal(tester, find.text('Agent hooks'));

    expect(
      find.text('Not found on this Mac: its hooks work once it is installed'),
      findsOneWidget,
    );
    expect(find.text('Installed'), findsOneWidget, reason: 'codex only');
    expect(find.text('MCP server not installed'), findsNothing);
    expect(find.text('Install'), findsNothing);
    expect(find.text('Remove'), findsNWidgets(2));
  });

  testWidgets('a foreign server named saqlume is said and left alone', (
    tester,
  ) async {
    helper.reply('describe_hooks', {
      'hooks': [
        {
          'vendor': 'codex',
          'state': 'ready',
          'config_path': '/Users/owner/.codex/hooks.json',
          'mcp': 'conflict',
        },
      ],
    });
    await openSettings(tester);

    await reveal(tester, find.text('Agent hooks'));

    expect(
      find.text('Another MCP server is already named saqlume'),
      findsOneWidget,
    );
    expect(find.text('Install'), findsNothing);
  });

  /// Codex will not run a handler it has never shown its owner — it says «1
  /// hook needs review before it can run» — and no press here can lift that:
  /// the review is Codex's own screen, where the owner sees the command before
  /// it runs inside his loop. So the row says where to go and offers nothing
  /// that would only write the same file again.
  testWidgets('a hook codex has not been shown says where to trust it', (
    tester,
  ) async {
    helper.reply('describe_hooks', {
      'hooks': [
        {
          'vendor': 'codex',
          'state': 'needsRepair',
          'reasons': ['hooksNotTrusted'],
          'config_path': '/Users/owner/.codex/hooks.json',
        },
      ],
    });
    await openSettings(tester);

    await reveal(tester, find.text('Agent hooks'));

    expect(
      find.text(
        'Installed, but Codex has not been shown it — open /hooks there and '
        'trust it',
      ),
      findsOneWidget,
    );
    expect(
      find.text('Repair'),
      findsNothing,
      reason: 'no press of ours writes trust',
    );
    expect(find.text('Remove'), findsOneWidget);
  });

  /// A review that is missing beside a fault a press can lift: the press is
  /// still offered, because half of this is ours to fix.
  testWidgets('a repairable fault beside a missing review keeps its press', (
    tester,
  ) async {
    helper.reply('describe_hooks', {
      'hooks': [
        {
          'vendor': 'codex',
          'state': 'needsRepair',
          'reasons': ['eventsMissing', 'hooksNotTrusted'],
          'config_path': '/Users/owner/.codex/hooks.json',
        },
      ],
    });
    await openSettings(tester);

    await reveal(tester, find.text('Agent hooks'));

    expect(
      find.text(
        'Installed, but some events are missing, Codex has not been shown it '
        '— open /hooks there and trust it',
      ),
      findsOneWidget,
    );
    expect(find.text('Repair'), findsOneWidget);
  });

  /// The state measured on the owner's own machine the day this was written:
  /// the configuration is perfect and the bridge under it is three days old,
  /// because publishing happens only when this button is pressed.
  ///
  /// The bridge's press stands beside the sentence about it; a row keeps a
  /// press of its own only for a fault of its own.
  testWidgets('a bridge older than the build offers repair and says why', (
    tester,
  ) async {
    helper.reply('describe_hooks', {
      'hooks': [
        {
          'vendor': 'codex',
          'state': 'ready',
          'config_path': '/Users/owner/.codex/hooks.json',
        },
        {
          'vendor': 'claude',
          'state': 'needsRepair',
          'reasons': ['bridgeStale', 'eventsMissing'],
          'config_path': '/Users/owner/.claude/settings.json',
        },
      ],
    });
    await openSettings(tester);

    await reveal(tester, find.text('Agent hooks'));

    expect(
      find.text(
        'The published hook bridge is older than this build. Repairing '
        'republishes it for every agent at once.',
      ),
      findsOneWidget,
      reason: 'one bridge, so one sentence above the rows',
    );
    expect(find.text('Installed, but some events are missing'), findsOneWidget);
    expect(
      find.byKey(const Key('hook-bridge-repair')),
      findsOneWidget,
      reason: 'the bridge\'s own press, beside its sentence',
    );
    expect(
      find.text('Repair'),
      findsNWidgets(2),
      reason: 'the bridge\'s, and the row that has a fault of its own',
    );
    expect(find.text('Install'), findsNothing);
  });

  /// The state the owner's machine was in the morning this was written: both
  /// configurations perfect, the bridge under them three days old. Nothing is
  /// wrong with either row on its own, so neither row claims anything is — and
  /// neither offers a press of its own. Three buttons that did one thing were
  /// what the owner asked about on 2026-09-18.
  testWidgets('a stale bridge is said once and repaired once', (tester) async {
    helper.reply('describe_hooks', {
      'hooks': [
        {
          'vendor': 'codex',
          'state': 'needsRepair',
          'reasons': ['bridgeStale'],
          'config_path': '/Users/owner/.codex/hooks.json',
        },
        {
          'vendor': 'claude',
          'state': 'needsRepair',
          'reasons': ['bridgeStale'],
          'config_path': '/Users/owner/.claude/settings.json',
        },
      ],
    });
    await openSettings(tester);

    await reveal(tester, find.text('Agent hooks'));

    expect(
      find.text(
        'The published hook bridge is older than this build. Repairing '
        'republishes it for every agent at once.',
      ),
      findsOneWidget,
    );
    expect(
      find.text('Installed'),
      findsNWidgets(2),
      reason: 'and nothing more',
    );
    expect(find.text('Repair'), findsOneWidget);

    await tester.tap(find.byKey(const Key('hook-bridge-repair')));
    await tester.pumpAndSettle();

    // Any hook that stands will do: a press republishes the bridge and writes
    // every standing configuration again. The first one that named it is asked.
    expect(payloadOf('install_hook'), {'vendor': 'codex'});
  });

  /// A review that is missing beside a stale bridge: the row has nothing a
  /// press of its own could lift, so the bridge's press is the only one.
  testWidgets('a missing review beside a stale bridge leaves the press to it', (
    tester,
  ) async {
    helper.reply('describe_hooks', {
      'hooks': [
        {
          'vendor': 'codex',
          'state': 'needsRepair',
          'reasons': ['bridgeStale', 'hooksNotTrusted'],
          'config_path': '/Users/owner/.codex/hooks.json',
        },
      ],
    });
    await openSettings(tester);

    await reveal(tester, find.text('Agent hooks'));

    expect(find.byKey(const Key('hook-bridge-repair')), findsOneWidget);
    expect(find.text('Repair'), findsOneWidget);
  });

  testWidgets('a missing bridge is said once and published once', (
    tester,
  ) async {
    helper.reply('describe_hooks', {
      'hooks': [
        {
          'vendor': 'claude',
          'state': 'needsRepair',
          'reasons': ['bridgeMissing'],
          'config_path': '/Users/owner/.claude/settings.json',
        },
      ],
    });
    await openSettings(tester);

    await reveal(tester, find.text('Agent hooks'));

    expect(
      find.text(
        'The hook bridge is not there. Repairing publishes it again for every '
        'agent at once.',
      ),
      findsOneWidget,
    );
    expect(find.text('Repair'), findsOneWidget);
    await tester.tap(find.byKey(const Key('hook-bridge-repair')));
    await tester.pumpAndSettle();
    expect(payloadOf('install_hook'), {'vendor': 'claude'});
  });

  /// Installing and removing would both fail on a file that does not parse, so
  /// the row names it and offers nothing: a button that always refuses is worse
  /// than the sentence saying why.
  testWidgets('a configuration that cannot be read is named, not acted on', (
    tester,
  ) async {
    helper.reply('describe_hooks', {
      'hooks': [
        {
          'vendor': 'codex',
          'state': 'unreadable',
          'config_path': '/Users/owner/.codex/hooks.json',
        },
        {
          'vendor': 'claude',
          'state': 'ready',
          'config_path': '/Users/owner/.claude/settings.json',
        },
      ],
    });
    await openSettings(tester);

    await reveal(tester, find.text('Agent hooks'));

    expect(
      find.text(
        '/Users/owner/.codex/hooks.json cannot be read; repair it by hand',
      ),
      findsOneWidget,
    );
    expect(find.text('Install'), findsNothing);
    expect(find.text('Repair'), findsNothing);
    expect(find.text('Remove'), findsOneWidget, reason: 'the readable one');
  });

  /// The helper is restarted by a registration cycle rather than by a build, so
  /// a new panel talking to an older helper is an ordinary Tuesday. It answers
  /// «unknown_request», and the section falls back to what it always offered.
  testWidgets('an older helper that cannot answer keeps both buttons', (
    tester,
  ) async {
    helper.refuse(
      'describe_hooks',
      code: 'unknown_request',
      message: 'Unknown saqlume request type',
    );
    await openSettings(tester);

    await reveal(tester, find.text('Agent hooks'));

    expect(find.text('Install'), findsNWidgets(3));
    expect(find.text('Repair'), findsNWidgets(3));
    expect(find.text('Installed'), findsNothing);
  });

  testWidgets('asks again after a press, so the row answers for the press', (
    tester,
  ) async {
    helper.reply('describe_hooks', {
      'hooks': [
        {
          'vendor': 'codex',
          'state': 'absent',
          'config_path': '/Users/owner/.codex/hooks.json',
        },
        {
          'vendor': 'claude',
          'state': 'ready',
          'config_path': '/Users/owner/.claude/settings.json',
        },
      ],
    });
    await openSettings(tester);
    await reveal(tester, find.text('Agent hooks'));

    final asked = helper.requests
        .where((request) => request.type == 'describe_hooks')
        .length;

    await tester.tap(find.text('Install'));
    await tester.pumpAndSettle();

    expect(payloadOf('install_hook'), {'vendor': 'codex'});
    expect(
      helper.requests
          .where((request) => request.type == 'describe_hooks')
          .length,
      asked + 1,
      reason: 'the press is answered by a fresh reading, not by the old one',
    );
  });

  testWidgets('saves a Telegram token and shows the binding code', (
    tester,
  ) async {
    helper.reply('begin_binding', {
      'display_code': 'SQ-7781',
      'expires_at': '2026-08-24T09:10:00.000Z',
    });
    await openSettings(tester);

    await reveal(tester, find.text('Save token'));
    // The token's own field, which is the obscured one: the page has others.
    await tester.enterText(
      find.byWidgetPredicate(
        (widget) => widget is TextField && widget.obscureText,
      ),
      '100000:token',
    );
    await tester.tap(find.text('Save token'));
    await tester.pumpAndSettle();
    expect(payloadOf('set_telegram_token'), {'token': '100000:token'});
    // The field is obscured and clears itself, so saving used to look exactly
    // like doing nothing: there was no word anywhere that a token was stored.
    expect(find.text('Bot token saved.'), findsOneWidget);

    await reveal(tester, find.text('Link a chat'));
    await tester.tap(find.text('Link a chat'));
    await tester.pumpAndSettle();
    expect(find.textContaining('SQ-7781'), findsOneWidget);
  });

  testWidgets('says whether a bot token is stored', (tester) async {
    await openSettings(tester);
    await reveal(tester, find.text('No bot token stored.'));
    expect(find.text('No bot token stored.'), findsOneWidget);
  });

  testWidgets('says when a bot token is already stored', (tester) async {
    await openSettings(tester, telegram: telegramChannelJson(hasToken: true));
    // elsewhere and finding it gone looked identical to never having saved one.
    await reveal(tester, find.text('Bot token stored.'));
    expect(find.text('Bot token stored.'), findsOneWidget);
  });

  /// Linux: a locked KWallet cannot say whether a token is there (task 109).
  testWidgets('says when the secret store is locked', (tester) async {
    await openSettings(
      tester,
      telegram: telegramChannelJson(storeLocked: true),
    );
    const said =
        'The secret store is locked: open KWallet to see whether a bot token '
        'is stored.';
    await reveal(tester, find.text(said));
    expect(find.text(said), findsOneWidget);
    expect(find.text('No bot token stored.'), findsNothing);
  });

  testWidgets('says when no chat is linked', (tester) async {
    await openSettings(tester);
    await reveal(tester, find.text('No chat linked.'));
    expect(find.text('No chat linked.'), findsOneWidget);
  });

  testWidgets('says when a chat is linked', (tester) async {
    await openSettings(tester, telegram: telegramChannelJson(chatLinked: true));
    await reveal(tester, find.text('Chat linked.'));
    expect(find.text('Chat linked.'), findsOneWidget);
  });

  /// Relinking: the helper overwrites a binding without complaint, so the panel
  /// must be able to hand over a fresh code while a chat is already linked. The
  /// first cut of the status line swallowed it.
  testWidgets('offers a fresh code when a chat is already linked', (
    tester,
  ) async {
    helper.reply('begin_binding', {
      'display_code': 'SQ-7781',
      'expires_at': '2026-08-24T09:10:00.000Z',
    });
    await openSettings(tester, telegram: telegramChannelJson(chatLinked: true));
    await reveal(tester, find.text('Chat linked.'));
    expect(find.text('Chat linked.'), findsOneWidget);

    await reveal(tester, find.text('Link a chat'));
    await tester.tap(find.text('Link a chat'));
    await tester.pumpAndSettle();

    expect(find.textContaining('SQ-7781'), findsOneWidget);
  });

  /// Relinking end to end, which no single boolean could express: the chat is
  /// linked before and after, and the only thing that changes is that the code
  /// is spent. The helper says so; the panel could never work it out.
  testWidgets('drops the code once the helper says it was used', (
    tester,
  ) async {
    helper.reply('begin_binding', {
      'display_code': 'SQ-7781',
      'expires_at': '2026-08-24T09:10:00.000Z',
    });
    await openSettings(tester, telegram: telegramChannelJson(chatLinked: true));

    await reveal(tester, find.text('Link a chat'));
    await tester.tap(find.text('Link a chat'));
    await tester.pumpAndSettle();
    helper.publish(
      snapshotJson(
        telegram: telegramChannelJson(chatLinked: true, bindPending: true),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('SQ-7781'), findsOneWidget);

    helper.publish(
      snapshotJson(
        capturedAt: '2026-08-24T09:05:00.000Z',
        telegram: telegramChannelJson(chatLinked: true),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('SQ-7781'), findsNothing);
    expect(find.text('Chat linked.'), findsOneWidget);
  });

  /// A code nobody used and nobody cancelled. Nothing on the helper sweeps it —
  /// expiry is only noticed when someone tries the code — so the panel reads it
  /// against the helper's own clock rather than this machine's.
  testWidgets('drops the code once it has expired', (tester) async {
    helper.reply('begin_binding', {
      'display_code': 'SQ-7781',
      'expires_at': '2026-08-24T09:10:00.000Z',
    });
    await openSettings(tester);

    await reveal(tester, find.text('Link a chat'));
    await tester.tap(find.text('Link a chat'));
    await tester.pumpAndSettle();
    expect(find.textContaining('SQ-7781'), findsOneWidget);

    helper.publish(
      snapshotJson(
        capturedAt: '2026-08-24T09:11:00.000Z',
        telegram: telegramChannelJson(bindPending: true),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('SQ-7781'), findsNothing);
  });

  /// A snapshot taken before the code was asked for cannot say the code is
  /// spent. Believing one would blink the code off the screen for the five
  /// seconds until the next snapshot.
  testWidgets('keeps the code against a snapshot older than the request', (
    tester,
  ) async {
    helper.reply('begin_binding', {
      'display_code': 'SQ-7781',
      'expires_at': '2026-08-24T09:10:00.000Z',
    });
    await openSettings(tester);

    await reveal(tester, find.text('Link a chat'));
    await tester.tap(find.text('Link a chat'));
    await tester.pumpAndSettle();

    expect(find.textContaining('SQ-7781'), findsOneWidget);
  });

  /// The defect this whole pair of flags exists for: the bind succeeds in
  /// Telegram, the helper answers there, and the panel went on telling the
  /// owner to send a code that had already been used.
  testWidgets('stops asking for /bind once a chat is linked', (tester) async {
    helper.reply('begin_binding', {
      'display_code': 'SQ-7781',
      'expires_at': '2026-08-24T09:10:00.000Z',
    });
    await openSettings(tester);

    await reveal(tester, find.text('Link a chat'));
    await tester.tap(find.text('Link a chat'));
    await tester.pumpAndSettle();
    expect(find.textContaining('SQ-7781'), findsOneWidget);

    helper.publish(
      snapshotJson(
        capturedAt: '2026-08-24T09:05:00.000Z',
        telegram: telegramChannelJson(chatLinked: true),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('SQ-7781'), findsNothing);
    expect(find.text('Chat linked.'), findsOneWidget);
  });

  testWidgets('shows the manifest before it exports anything', (tester) async {
    helper.reply('preview_diagnostics', {
      'version': 1,
      'created_at': fixedCapturedAt,
      'files': [
        {
          'path': 'logs/helper.log',
          'fields': ['timestamp', 'component', 'operation'],
        },
      ],
      'approval_hash': 'a' * 64,
    });
    helper.reply('export_diagnostics', {
      'filename': 'saqlume-diagnostics-aaaaaaaaaaaa.json',
    });
    await openSettings(tester);

    await reveal(tester, find.text('Preview export'));
    await tester.tap(find.text('Preview export'));
    await tester.pumpAndSettle();

    expect(find.text('logs/helper.log'), findsOneWidget);
    expect(find.text('timestamp, component, operation'), findsOneWidget);
    expect(
      helper.requests.any((request) => request.type == 'export_diagnostics'),
      isFalse,
      reason: 'nothing is written before the owner has seen the manifest',
    );

    await tester.tap(find.widgetWithText(FilledButton, 'Export'));
    await tester.pumpAndSettle();

    expect(payloadOf('export_diagnostics')['manifest_hash'], 'a' * 64);
  });

  /// Task 429: the removal goes through the helper, and one the owner took
  /// off cannot say what it set up. It is registered for the time being on
  /// his word, then the removal goes as ever.
  group('removing saqlume with the helper taken off', () {
    Future<AppController> takenOff(WidgetTester tester) async {
      host
        ..reply('registerHelper', 'enabled')
        ..hold('registerHelper');
      final controller = await openSettings(tester);
      // As the Mac answers «Unregister helper» since task 430.
      host
        ..reply('withdrawHelper', 'withdrawn')
        ..reply('helperStatus', 'withdrawn');
      await tester.runAsync(controller.unregisterHelper);
      await helper.breakConnection();
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(controller.isConnected, isFalse);
      return controller;
    }

    Future<void> pressRemove(WidgetTester tester) async {
      await reveal(tester, find.text('Remove saqlume from this Mac'));
      await tester.tap(find.text('Remove saqlume from this Mac'));
      await tester.pumpAndSettle();
    }

    List<String> asked() =>
        helper.requests.map((request) => request.type).toList();

    testWidgets('asks first, and a «Cancel» registers nothing', (tester) async {
      await takenOff(tester);

      await pressRemove(tester);
      expect(find.text('The helper is not registered'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();

      expect(
        host.calls.map((call) => call.method),
        isNot(contains('registerHelper')),
      );
      expect(asked(), isNot(contains('prepare_uninstall')));
    });

    testWidgets('registers, then shows what the removal takes', (tester) async {
      helper.reply('prepare_uninstall', {
        'integrations': ['codex_hook'],
        'data_directory_basename': 'saqlume',
        'service_management_owned_by_ui': true,
      });
      final controller = await takenOff(tester);

      await pressRemove(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Register and go on'));
      await tester.pump();
      await tester.runAsync(pumpEventQueue);
      expect(host.calls.map((call) => call.method), contains('registerHelper'));
      // Said on the removal's button too, where the owner pressed, not only
      // on the helper's card higher up the page (review of task 429).
      await tester.pump();
      // And on the notice over the window, whose press it is too (task 430).
      expect(find.text('Registering…'), findsNWidgets(3));
      helper
        ..acceptsConnections = true
        ..allowReconnect();
      host.letGo('registerHelper');
      for (var i = 0; i < 50 && !controller.isConnected; i++) {
        await tester.runAsync(pumpEventQueue);
      }
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();

      expect(find.text('· the Codex hook and MCP server'), findsOneWidget);
      expect(asked(), isNot(contains('remove_integrations')));
    });

    testWidgets('a registration that stops at Login Items takes nothing', (
      tester,
    ) async {
      final controller = await takenOff(tester);
      host
        ..reply('registerHelper', 'requires_approval')
        ..letGo('registerHelper');

      await pressRemove(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Register and go on'));
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(pumpEventQueue);
      }
      await tester.pumpAndSettle();

      expect(asked(), isNot(contains('prepare_uninstall')));
      expect(asked(), isNot(contains('remove_integrations')));
      expect(
        controller.operationError,
        'macOS holds the helper until you allow it in Login Items. Allow it '
        'and repeat the action.',
      );
    });
  });

  /// Task 471: with no `claude` to ask, the server stays in Claude Code's
  /// list, and the owner is told the command that takes it out.
  testWidgets('on the Mac a server left in Claude Code is said with its '
      'command', (tester) async {
    helper.reply('describe_hooks', {
      'hooks': [
        {
          'vendor': 'claude',
          'state': 'ready',
          'config_path': '/Users/owner/.claude/settings.json',
          'mcp': 'installed',
        },
      ],
    });
    helper.reply('prepare_uninstall', {
      'integrations': ['claude_hook'],
      'data_directory_basename': 'saqlume',
      'service_management_owned_by_ui': true,
    });
    helper.reply('remove_integrations', <String, Object?>{
      'hooks_left': ['/opt/work/claude-2', '/opt/work/codex-2'],
    });
    await openSettings(
      tester,
      claudeMcp: ClaudeMcpRegistration(
        claude: () async => null,
        serverPath: '/srv/saqlume-mcp',
        environment: const {},
        home: '/Users/owner',
      ),
    );

    await reveal(tester, find.text('Remove saqlume from this Mac'));
    await tester.tap(find.text('Remove saqlume from this Mac'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    await helper.breakConnection();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();

    expect(host.calls.map((call) => call.method), contains('unregisterHelper'));
    expect(
      find.text(
        'saqlume could not read or change the settings in /opt/work/claude-2, '
        '/opt/work/codex-2, and its hooks may still be there. Take the entries '
        'with saqlume-hook out by hand.\n'
        'Claude Code still lists the saqlume MCP server. Remove it with: '
        'claude mcp remove --scope user saqlume',
      ),
      findsOneWidget,
    );
  });

  Object? quitArguments() =>
      host.calls.lastWhere((call) => call.method == 'quit').arguments;

  /// Presses «Remove saqlume from this Mac» and answers its window, up to
  /// the helper's stop: [helperGoes] is what goes on from there.
  Future<AppController> startRemoval(
    WidgetTester tester, {
    bool data = false,
    Map<String, Object?> removed = const {},
    ClaudeThemeShelf? claudeThemes,
  }) async {
    helper
      ..reply('prepare_uninstall', {
        'integrations': ['codex_hook'],
        'data_directory_basename': 'saqlume',
        'service_management_owned_by_ui': true,
      })
      ..reply('remove_integrations', removed);
    final controller = await openSettings(tester, claudeThemes: claudeThemes);
    await reveal(tester, find.text('Remove saqlume from this Mac'));
    await tester.tap(find.text('Remove saqlume from this Mac'));
    await tester.pumpAndSettle();
    if (data) {
      await tester.tap(find.text('Move data and caches to the Trash'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    return controller;
  }

  Future<void> helperGoes(WidgetTester tester) async {
    await helper.breakConnection();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
  }

  /// The host's steps of a removal, in order.
  List<String> removalSteps() => [
    for (final call in host.calls)
      if (const {
        'unregisterHelper',
        'trashLocalData',
        'trashApp',
        'setMainAppLoginEnabled',
        'selectInFinder',
        'quit',
      }.contains(call.method))
        call.method,
  ];

  testWidgets('a folder beside the data that stayed is said before the app '
      'goes, with all else that is left', (tester) async {
    host.reply('trashLocalData', {
      'stayed': ['${Platform.environment['HOME']}/Library/Logs/Saqlume'],
    });
    await startRemoval(
      tester,
      data: true,
      removed: {
        'hooks_left': ['/elsewhere/.codex'],
      },
    );
    await helperGoes(tester);

    expect(
      find.textContaining(
        'These did not go to the Trash: ~/Library/Logs/Saqlume.',
      ),
      findsOneWidget,
    );
    expect(removalSteps(), ['unregisterHelper', 'trashLocalData']);

    await tester.tap(find.widgetWithText(FilledButton, 'OK'));
    await tester.pumpAndSettle();
    expect(removalSteps().skip(2), ['trashApp', 'quit']);
  });

  /// The quit that ends a removal asks nothing, so what it would lose is
  /// said before the owner agrees; and a second press while codex is asked
  /// opens no second window (the review of task 640, finding 1).
  testWidgets('the removal names the text the quit would lose before the '
      'owner agrees', (tester) async {
    helper.reply('prepare_uninstall', {
      'integrations': ['codex_hook'],
      'data_directory_basename': 'saqlume',
      'service_management_owned_by_ui': true,
    });
    final controller = await openSettings(tester);
    final answers = <Completer<List<String>>>[];
    controller.unsentTexts = () {
      answers.add(Completer());
      return answers.last.future;
    };
    final button = find.widgetWithText(
      OutlinedButton,
      'Remove saqlume from this Mac',
    );
    await reveal(tester, button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(tester.widget<OutlinedButton>(button).onPressed, isNull);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(answers, hasLength(1));

    answers.single.complete(['docs', 'site']);
    await tester.pumpAndSettle();
    expect(find.text('Unsent text will be lost: docs, site.'), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(removalSteps(), isEmpty);
    expect(tester.widget<OutlinedButton>(button).onPressed, isNotNull);

    await tester.tap(button);
    await tester.pumpAndSettle();
    answers.last.complete([]);
    await tester.pumpAndSettle();
    expect(find.textContaining('Unsent text'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Remove'), findsOneWidget);
  });

  testWidgets('an app macOS would not move is left to the owner, shown in '
      'the Finder, and opens at login no more', (tester) async {
    host.fail('trashApp', PlatformException(code: 'trash_failed'));
    await startRemoval(tester);
    await helperGoes(tester);

    expect(find.text('Drag saqlume to the Trash to finish'), findsOneWidget);
    expect(find.text('/Applications/saqlume.app'), findsOneWidget);
    expect(removalSteps(), [
      'unregisterHelper',
      'trashApp',
      'setMainAppLoginEnabled',
    ]);

    await tester.tap(find.text('Show in Finder and quit'));
    await tester.pumpAndSettle();
    expect(removalSteps().skip(3), ['selectInFinder', 'quit']);
    expect(
      host.calls
          .firstWhere((call) => call.method == 'setMainAppLoginEnabled')
          .arguments,
      {'enabled': false},
    );
    expect(
      host.calls
          .firstWhere((call) => call.method == 'selectInFinder')
          .arguments,
      {'path': '/Applications/saqlume.app'},
    );
  });

  testWidgets('from a disk image the removal says the app stays, and tries '
      'nothing with it', (tester) async {
    host.reply('describeRemoval', {'folders': <String>[]});
    helper.reply('prepare_uninstall', {
      'integrations': ['codex_hook'],
      'data_directory_basename': 'saqlume',
      'service_management_owned_by_ui': true,
    });
    helper.reply('remove_integrations', <String, Object?>{});
    await openSettings(tester);
    await reveal(tester, find.text('Remove saqlume from this Mac'));
    await tester.tap(find.text('Remove saqlume from this Mac'));
    await tester.pumpAndSettle();

    expect(find.textContaining('itself, to the Trash'), findsNothing);
    expect(find.textContaining('it is open from a disk image'), findsOneWidget);
    expect(
      find.text('Open terminals will close, and saqlume will quit.'),
      findsOneWidget,
    );

    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    await helperGoes(tester);
    expect(removalSteps(), [
      'unregisterHelper',
      'setMainAppLoginEnabled',
      'quit',
    ]);
  });

  /// The removal outlives its card: its windows are the app's own, and the
  /// page the owner comes back to starts no second one.
  testWidgets('a removal goes on when the owner leaves the settings', (
    tester,
  ) async {
    host.fail('trashApp', PlatformException(code: 'trash_failed'));
    final controller = await startRemoval(
      tester,
      removed: {
        'hooks_left': ['/elsewhere/.codex'],
      },
    );
    controller.openSection(DashboardSection.overview);
    await tester.pumpAndSettle();
    expect(find.text('Remove saqlume from this Mac'), findsNothing);
    controller.openSection(DashboardSection.settings);
    await tester.pumpAndSettle();
    await reveal(tester, find.text('Remove saqlume from this Mac'));
    expect(
      tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Remove saqlume from this Mac'),
          )
          .onPressed,
      isNull,
    );
    controller.openSection(DashboardSection.overview);
    await tester.pumpAndSettle();

    await helperGoes(tester);
    expect(find.textContaining('/elsewhere/.codex'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'OK'));
    await tester.pumpAndSettle();
    expect(find.text('Drag saqlume to the Trash to finish'), findsOneWidget);
    await tester.tap(find.text('Show in Finder and quit'));
    await tester.pumpAndSettle();
    expect(removalSteps().last, 'quit');
    expect(controller.isUninstalling, isFalse);
  });

  testWidgets('removes integrations, stops the helper, then takes the data', (
    tester,
  ) async {
    helper.reply('prepare_uninstall', {
      'integrations': ['codex_hook', 'claude_hook', 'agy_hook', 'telegram'],
      'data_directory_basename': 'saqlume',
      'service_management_owned_by_ui': true,
    });
    // A helper of task 110 says what of Telegram may be left; the window
    // passes over a field it does not read.
    helper.reply('remove_integrations', {'telegram_left': 'locked'});
    final controller = await openSettings(tester);
    // The window's part: its terminals and its journal let go of the data
    // before it goes (the owner's word of 2026-11-01).
    controller.beforeLocalDataGoes(() async {
      host.calls.add(const MethodCall('the window lets go'));
    });

    await reveal(tester, find.text('Remove saqlume from this Mac'));
    await tester.tap(find.text('Remove saqlume from this Mac'));
    await tester.pumpAndSettle();

    expect(find.text('· the Codex hook and MCP server'), findsOneWidget);
    expect(find.text('· the Claude hook and MCP server'), findsOneWidget);
    expect(find.text('· the Antigravity hook'), findsOneWidget);
    expect(find.textContaining('autostart'), findsNothing);
    expect(
      find.text('· itself, to the Trash: /Applications/saqlume.app'),
      findsOneWidget,
    );
    expect(
      find.text(
        'Open terminals will close, and saqlume will quit. Until you empty '
        'the Trash, you can put saqlume back.',
      ),
      findsOneWidget,
    );
    for (final folder in [
      '~/Library/Application Support/Saqlume',
      '~/Library/Logs/Saqlume',
      '~/Library/Caches/com.saqlume.Saqlume.helper',
    ]) {
      expect(find.text(folder), findsOneWidget);
    }

    await tester.tap(find.text('Move data and caches to the Trash'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();

    expect(
      helper.requests.map((request) => request.type),
      containsAllInOrder(['remove_integrations', 'shutdown']),
    );
    expect(
      host.calls.map((call) => call.method),
      isNot(contains('trashLocalData')),
      reason: 'the data stays until the helper is actually gone',
    );

    await helper.breakConnection();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();

    expect(
      host.calls.map((call) => call.method).toList(),
      containsAllInOrder([
        'unregisterHelper',
        'the window lets go',
        'trashLocalData',
        'trashApp',
        'quit',
      ]),
    );
    expect(quitArguments(), {'asked': true});
  });

  /// Task 421: the Mac keeps its words — launchd, the Keychain, the Mac and
  /// the Trash for the app — while Linux has its own (the case below).
  testWidgets('on the Mac the page and the removal name the Mac and launchd', (
    tester,
  ) async {
    helper.reply('prepare_uninstall', {
      'integrations': ['telegram'],
      'data_directory_basename': 'saqlume',
      'service_management_owned_by_ui': true,
    });
    await openSettings(tester);
    expect(
      find.textContaining('Registration says what launchd knows.'),
      findsOneWidget,
    );
    expect(find.textContaining('kept in the Keychain'), findsOneWidget);

    await reveal(tester, find.text('Remove saqlume from this Mac'));
    await tester.tap(find.text('Remove saqlume from this Mac'));
    await tester.pumpAndSettle();
    expect(find.text('Remove saqlume from this Mac?'), findsOneWidget);
    expect(
      find.text('· itself, to the Trash: /Applications/saqlume.app'),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
  });

  /// Task 421: on Linux the page says what Linux has — systemd, KWallet, this
  /// computer — and the removal ends with the folder the window's program
  /// lies in, which no Trash takes away: started again, it sets the helper
  /// up again.
  testWidgets('on Linux the page names systemd, KWallet and the computer, '
      'and the removal the program\'s folder', (tester) async {
    debugKeysSystem = PlacesSystem.linux;
    addTearDown(() => debugKeysSystem = null);
    final home = Directory.systemTemp.createTempSync('settings_linux');
    addTearDown(() => home.deleteSync(recursive: true));
    final environment = {'HOME': home.path};
    final window = '${home.path}/Applications/saqlume/saqlume';
    NativeControl.linux = LinuxHost(
      places: Places.of(
        environment: environment,
        system: PlacesSystem.linux,
        placesJson: '',
        uid: 1000,
      ),
      environment: environment,
      memory: WindowMemoryFile('${home.path}/window.json'),
      windowProgram: window,
      run: (program, arguments) async {
        final answer = switch (arguments.first) {
          'status' => {'state': 'running', 'window': window},
          'uninstall' => {'result': 'uninstalled'},
          _ => <String, Object?>{},
        };
        return ProcessResult(1, 0, jsonEncode(answer), '');
      },
    );
    addTearDown(() => NativeControl.linux = null);
    final installed = NativeControl.linux!.installedHelper;
    for (final program in [installed, NativeControl.linux!.bundledHelper]) {
      File(program)
        ..createSync(recursive: true)
        ..writeAsStringSync('elf');
    }
    helper.reply('prepare_uninstall', {
      'integrations': ['codex_hook', 'claude_hook', 'agy_hook', 'telegram'],
      'data_directory_basename': 'saqlume',
      'service_management_owned_by_ui': true,
    });
    helper.reply('remove_integrations', <String, Object?>{});
    await openSettings(tester);
    expect(
      find.textContaining(
        "Registration says what systemd knows of the helper's service.",
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining("in the system's secret store (KWallet)"),
      findsOneWidget,
    );
    expect(find.textContaining('launchd'), findsNothing);
    expect(find.textContaining('Keychain'), findsNothing);
    expect(find.textContaining('this Mac'), findsNothing);

    await reveal(tester, find.text('Remove saqlume from this computer'));
    await tester.tap(find.text('Remove saqlume from this computer'));
    await tester.pumpAndSettle();
    expect(find.text('Remove saqlume from this computer?'), findsOneWidget);
    expect(
      find.textContaining(
        "Then delete the program's folder ~/Applications/saqlume yourself",
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Move the application'), findsNothing);
    for (final line in [
      '· the Codex hook and MCP server',
      '· the Claude hook and MCP server',
      '· the Antigravity hook',
      '· the autostart entry and the menu entry',
    ]) {
      expect(find.text(line), findsOneWidget, reason: line);
    }

    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    await helper.breakConnection();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'saqlume removed its integrations. Delete the program\'s folder '
        '~/Applications/saqlume to finish — until you do, starting saqlume '
        'from it sets up the helper again, without asking.',
      ),
      findsOneWidget,
    );
  });

  /// Task 431: a helper set up under another XDG_DATA_HOME keeps its data
  /// there; the dialog names that folder under the window's, and «move the
  /// data» takes both to the Trash.
  testWidgets('on Linux the removal names the helper\'s other data folder '
      'and takes it to the Trash', (tester) async {
    debugKeysSystem = PlacesSystem.linux;
    addTearDown(() => debugKeysSystem = null);
    final home = Directory.systemTemp.createTempSync('settings_linux');
    addTearDown(() => home.deleteSync(recursive: true));
    final environment = {'HOME': home.path};
    final other = '${home.path}/elsewhere/saqlume';
    final window = '${home.path}/Applications/saqlume/saqlume';
    final linux = NativeControl.linux = LinuxHost(
      places: Places.of(
        environment: environment,
        system: PlacesSystem.linux,
        placesJson: '',
        uid: 1000,
      ),
      environment: environment,
      memory: WindowMemoryFile('${home.path}/window.json'),
      windowProgram: window,
      run: (program, arguments) async {
        final answer = switch (arguments.first) {
          'status' => {'state': 'running', 'window': window},
          'uninstall' => {'result': 'uninstalled', 'data': other},
          _ => <String, Object?>{},
        };
        return ProcessResult(1, 0, jsonEncode(answer), '');
      },
    );
    addTearDown(() => NativeControl.linux = null);
    File(linux.bundledHelper)
      ..createSync(recursive: true)
      ..writeAsStringSync('elf');
    for (final folder in [linux.places.data, other]) {
      File('$folder/places.json').createSync(recursive: true);
    }
    helper.reply('prepare_uninstall', {
      'integrations': ['telegram'],
      'data_directory_basename': 'saqlume',
      'data_directory': other,
      'service_management_owned_by_ui': true,
    });
    helper.reply('remove_integrations', <String, Object?>{});
    final controller = await openSettings(tester);
    controller.beforeLocalDataGoes(() async {});

    await reveal(tester, find.text('Remove saqlume from this computer'));
    await tester.tap(find.text('Remove saqlume from this computer'));
    await tester.pumpAndSettle();
    expect(find.text('~/.local/share/saqlume'), findsOneWidget);
    expect(find.text('~/elsewhere/saqlume'), findsOneWidget);

    await tester.tap(find.text('Move local data to the Trash'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    await helper.breakConnection();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();

    expect(Directory(other).existsSync(), isFalse);
    expect(Directory(linux.places.data).existsSync(), isFalse);
    expect(host.calls.map((call) => call.method), contains('quit'));
  });

  /// Task 431: what stayed is named, the helper's folder on another volume
  /// before the window lets go, and an uninstall stopped halfway where.
  testWidgets('on Linux a refusal of the removal names the folder that '
      'stayed', (tester) async {
    final home = Directory.systemTemp.createTempSync('settings_linux');
    addTearDown(() => home.deleteSync(recursive: true));
    final environment = {'HOME': home.path};
    final other = '${home.path}/elsewhere/saqlume';
    var uninstall = <String, Object?>{'result': 'uninstalled'};
    final linux = NativeControl.linux = LinuxHost(
      places: Places.of(
        environment: environment,
        system: PlacesSystem.linux,
        placesJson: '',
        uid: 1000,
      ),
      environment: environment,
      memory: WindowMemoryFile('${home.path}/window.json'),
      windowProgram: '${home.path}/bundle/saqlume',
      run: (program, arguments) async => program == 'stat'
          ? ProcessResult(
              1,
              0,
              [for (final path in arguments.skip(4)) path == other ? 9 : 1]
                  .join('\n'),
              '',
            )
          : ProcessResult(1, 0, jsonEncode(uninstall), ''),
    );
    addTearDown(() => NativeControl.linux = null);
    for (final folder in [linux.places.data, other]) {
      File('$folder/places.json').createSync(recursive: true);
    }
    final controller = await openSettings(tester);
    var letGo = false;
    controller.beforeLocalDataGoes(() async => letGo = true);

    expect(await controller.trashLocalDataAndQuit(extra: [other]), isFalse);
    expect(letGo, isFalse);
    expect(
      controller.operationError,
      'saqlume could not move to the Trash: ~/elsewhere/saqlume',
    );
    expect(Directory(other).existsSync(), isTrue);

    File(linux.bundledHelper).createSync(recursive: true);
    uninstall = {
      'result': 'failed',
      'reason': 'remove_failed',
      'path': '$other/bin',
    };
    expect(await controller.removeHelper(), isFalse);
    expect(
      controller.operationError,
      "The helper's program did not finish uninstall (remove_failed). "
      'Left: ~/elsewhere/saqlume/bin',
    );
  });

  /// After a refusal of the Trash the service is gone, and the next removal
  /// sets the helper up under the window's folder: the folder the first one
  /// left is named in the dialog and goes too (review of task 431, finding
  /// 2).
  testWidgets('on Linux the removal again takes the folder an earlier one '
      'left', (tester) async {
    debugKeysSystem = PlacesSystem.linux;
    addTearDown(() => debugKeysSystem = null);
    final home = Directory.systemTemp.createTempSync('settings_linux');
    addTearDown(() => home.deleteSync(recursive: true));
    final environment = {'HOME': home.path};
    final other = '${home.path}/elsewhere/saqlume';
    final window = '${home.path}/Applications/saqlume/saqlume';
    late final LinuxHost linux;
    linux = NativeControl.linux = LinuxHost(
      places: Places.of(
        environment: environment,
        system: PlacesSystem.linux,
        placesJson: '',
        uid: 1000,
      ),
      environment: environment,
      memory: WindowMemoryFile('${home.path}/window.json'),
      windowProgram: window,
      run: (program, arguments) async {
        final answer = switch (arguments.first) {
          'status' => {'state': 'running', 'window': window},
          'uninstall' => {'result': 'uninstalled', 'data': linux.places.data},
          _ => <String, Object?>{},
        };
        return ProcessResult(1, 0, jsonEncode(answer), '');
      },
    );
    addTearDown(() => NativeControl.linux = null);
    linux.removedData = other;
    File(linux.bundledHelper)
      ..createSync(recursive: true)
      ..writeAsStringSync('elf');
    for (final folder in [linux.places.data, other]) {
      File('$folder/places.json').createSync(recursive: true);
    }
    helper.reply('prepare_uninstall', {
      'integrations': ['telegram'],
      'data_directory_basename': 'saqlume',
      'data_directory': linux.places.data,
      'service_management_owned_by_ui': true,
    });
    helper.reply('remove_integrations', <String, Object?>{});
    final controller = await openSettings(tester);
    controller.beforeLocalDataGoes(() async {});

    await reveal(tester, find.text('Remove saqlume from this computer'));
    await tester.tap(find.text('Remove saqlume from this computer'));
    await tester.pumpAndSettle();
    expect(find.text('~/elsewhere/saqlume'), findsOneWidget);
    await tester.tap(find.text('Move local data to the Trash'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    await helper.breakConnection();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();

    expect(Directory(other).existsSync(), isFalse);
    expect(Directory(linux.places.data).existsSync(), isFalse);
  });

  /// One folder, the window's and the helper's: the dialog is as it was.
  testWidgets('on Linux a helper with the window\'s data folder adds no '
      'line', (tester) async {
    debugKeysSystem = PlacesSystem.linux;
    addTearDown(() => debugKeysSystem = null);
    final home = Directory.systemTemp.createTempSync('settings_linux');
    addTearDown(() => home.deleteSync(recursive: true));
    final environment = {'HOME': home.path};
    final linux = NativeControl.linux = LinuxHost(
      places: Places.of(
        environment: environment,
        system: PlacesSystem.linux,
        placesJson: '',
        uid: 1000,
      ),
      environment: environment,
      memory: WindowMemoryFile('${home.path}/window.json'),
      windowProgram: '${home.path}/bundle/saqlume',
      run: (_, _) async => ProcessResult(1, 0, '{}', ''),
    );
    addTearDown(() => NativeControl.linux = null);
    helper.reply('prepare_uninstall', {
      'integrations': ['telegram'],
      'data_directory_basename': 'saqlume',
      'data_directory': linux.places.data,
      'service_management_owned_by_ui': true,
    });
    await openSettings(tester);

    await reveal(tester, find.text('Remove saqlume from this computer'));
    await tester.tap(find.text('Remove saqlume from this computer'));
    await tester.pumpAndSettle();
    expect(find.text('Move local data to the Trash'), findsOneWidget);
    expect(find.text('~/.local/share/saqlume'), findsOneWidget);
    final lines = tester
        .widgetList<Text>(
          find.descendant(
            of: find.byType(CheckboxListTile),
            matching: find.byType(Text),
          ),
        )
        .map((text) => text.data)
        .where((data) => data != null && data.startsWith('~/'));
    expect(lines, ['~/.local/share/saqlume']);
  });

  /// Linux: the token's word comes with remove_integrations; the uninstall
  /// after it reads the channel already off and says none (review of task
  /// 111, finding 4).
  testWidgets('on Linux the removal keeps what remove_integrations said of '
      'the Telegram token', (tester) async {
    final home = Directory.systemTemp.createTempSync('settings_linux');
    addTearDown(() => home.deleteSync(recursive: true));
    final environment = {'HOME': home.path};
    NativeControl.linux = LinuxHost(
      places: Places.of(
        environment: environment,
        system: PlacesSystem.linux,
        placesJson: '',
        uid: 1000,
      ),
      environment: environment,
      memory: WindowMemoryFile('${home.path}/window.json'),
      windowProgram: '${home.path}/bundle/saqlume',
      run: (_, _) async => ProcessResult(1, 0, '{}', ''),
    );
    addTearDown(() => NativeControl.linux = null);
    helper.reply('remove_integrations', {'telegram_left': 'unavailable'});
    final controller = await openSettings(tester);

    expect(await controller.removeIntegrations(), isTrue);
    expect(controller.helperLeftovers?.telegram, 'unavailable');
  });

  /// The window quits once the data is in the Trash: a bar about the token
  /// went with it unread (review of task 111, round 2, finding 2).
  /// Task 112: on Linux KDE's dialog asks for every picture of the screen or
  /// of another app's window, so the card does not promise that the rule
  /// spares the owner the asking.
  testWidgets('on Linux the agent requests card says KDE\'s dialog asks for '
      'the screen', (tester) async {
    final home = Directory.systemTemp.createTempSync('settings_linux');
    addTearDown(() => home.deleteSync(recursive: true));
    final environment = {'HOME': home.path};
    NativeControl.linux = LinuxHost(
      places: Places.of(
        environment: environment,
        system: PlacesSystem.linux,
        placesJson: '',
        uid: 1000,
      ),
      environment: environment,
      memory: WindowMemoryFile('${home.path}/window.json'),
      windowProgram: '${home.path}/bundle/saqlume',
      run: (_, _) async => ProcessResult(1, 0, '{}', ''),
    );
    addTearDown(() => NativeControl.linux = null);
    await openSettings(tester);
    await reveal(tester, find.textContaining("in KDE's dialog each time"));
    expect(find.textContaining('A plaque asks you first unless'), findsNothing);
  });

  testWidgets('on Linux what the removal left waits for a press before the '
      'data goes, and the autostart and menu entries go with it', (
    tester,
  ) async {
    final home = Directory.systemTemp.createTempSync('settings_linux');
    addTearDown(() => home.deleteSync(recursive: true));
    final environment = {'HOME': home.path};
    final window = '${home.path}/bundle/saqlume';
    // Task 415: the removal takes the helper away with its hooks, by the
    // installed program's `uninstall`, not the button's `unregister`.
    final ran = <List<String>>[];
    NativeControl.linux = LinuxHost(
      places: Places.of(
        environment: environment,
        system: PlacesSystem.linux,
        placesJson: '',
        uid: 1000,
      ),
      environment: environment,
      memory: WindowMemoryFile('${home.path}/window.json'),
      windowProgram: window,
      run: (program, arguments) async {
        ran.add([program, ...arguments]);
        final answer = switch (arguments.first) {
          'status' => {'state': 'running', 'window': window},
          'uninstall' => {'result': 'uninstalled'},
          'unregister' => {'result': 'unregistered'},
          _ => <String, Object?>{},
        };
        return ProcessResult(1, 0, jsonEncode(answer), '');
      },
    );
    final installed = NativeControl.linux!.installedHelper;
    for (final program in [installed, NativeControl.linux!.bundledHelper]) {
      File(program)
        ..createSync(recursive: true)
        ..writeAsStringSync('elf');
    }
    addTearDown(() => NativeControl.linux = null);
    helper.reply('prepare_uninstall', {
      'integrations': ['telegram'],
      'data_directory_basename': 'saqlume',
      'service_management_owned_by_ui': true,
    });
    helper.reply('remove_integrations', {'telegram_left': 'unavailable'});
    // Task 112: the window opened at login; the removal takes the entry away.
    final linux = NativeControl.linux!;
    await linux.setOpenAtLogin(true);
    // Task 114: the window put itself into the menu; the removal takes it.
    File(linux.bundledIcon)
      ..createSync(recursive: true)
      ..writeAsStringSync('<svg/>');
    linux.placeInMenu();
    expect(File(linux.menuEntryPath).existsSync(), isTrue);
    expect(File(linux.menuIconPath).existsSync(), isTrue);
    final controller = await openSettings(tester);
    expect(find.text('Open Autostart'), findsOneWidget);
    var gone = false;
    controller.beforeLocalDataGoes(() async => gone = true);

    await reveal(tester, find.textContaining('Remove saqlume from'));
    await tester.tap(find.textContaining('Remove saqlume from'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move local data to the Trash'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    await helper.breakConnection();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.textContaining('no secret store answered'), findsOneWidget);
    expect(gone, isFalse, reason: 'the data waits for the press');

    await tester.tap(find.widgetWithText(FilledButton, 'OK'));
    await tester.pumpAndSettle();
    expect(gone, isTrue);
    expect(File(linux.autostartPath).existsSync(), isFalse);
    expect(File(linux.menuEntryPath).existsSync(), isFalse);
    expect(File(linux.menuIconPath).existsSync(), isFalse);
    expect(ran, anyElement(equals([installed, 'uninstall', '--json'])));
    expect(ran.map((command) => command[1]), isNot(contains('unregister')));
  });

  // The owner's word of 2026-11-13: «Сделай, чтобы удаление Saqlume убирало
  // её темы».
  testWidgets('the removal names saqlume\'s Claude Code theme and takes '
      'it away after the hooks', (tester) async {
    final root = Directory.systemTemp.createTempSync('settings_themes');
    addTearDown(() => root.deleteSync(recursive: true));
    final themes = Directory('${root.path}/.claude/themes')
      ..createSync(recursive: true);
    for (final name in ['saqlume', 'mine']) {
      File('${themes.path}/$name.json').writeAsStringSync('{}');
    }
    helper.reply('prepare_uninstall', {
      'integrations': ['claude_hook'],
      'data_directory_basename': 'saqlume',
      'service_management_owned_by_ui': true,
    });
    await openSettings(
      tester,
      claudeThemes: ClaudeThemeShelf('${root.path}/.claude', home: root.path),
    );

    await reveal(tester, find.text('Remove saqlume from this Mac'));
    await tester.tap(find.text('Remove saqlume from this Mac'));
    await tester.pumpAndSettle();

    expect(
      find.text('· its Claude Code theme: ~/.claude/themes/saqlume.json'),
      findsOneWidget,
    );

    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();

    expect(themes.listSync().map((entry) => entry.uri.pathSegments.last), [
      'mine.json',
    ]);
    expect(find.textContaining('could not remove its Claude'), findsNothing);
    await helper.breakConnection();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
  });

  testWidgets('a removal with no themes on the disk names none', (
    tester,
  ) async {
    final root = Directory.systemTemp.createTempSync('settings_themes');
    addTearDown(() => root.deleteSync(recursive: true));
    helper.reply('prepare_uninstall', {
      'integrations': ['claude_hook'],
      'data_directory_basename': 'saqlume',
      'service_management_owned_by_ui': true,
    });
    await openSettings(
      tester,
      claudeThemes: ClaudeThemeShelf(root.path, home: root.path),
    );

    await reveal(tester, find.text('Remove saqlume from this Mac'));
    await tester.tap(find.text('Remove saqlume from this Mac'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Claude Code theme'), findsNothing);
  });

  testWidgets('a removal that keeps the data takes the app all the same', (
    tester,
  ) async {
    await startRemoval(tester);
    expect(removalSteps(), isEmpty, reason: 'the helper is still there');
    await helperGoes(tester);

    expect(removalSteps(), ['unregisterHelper', 'trashApp', 'quit']);
    expect(quitArguments(), {'asked': true});
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('data the host would not move leaves the app where it was', (
    tester,
  ) async {
    host.fail(
      'trashLocalData',
      PlatformException(
        code: 'trash_failed',
        message: 'saqlume could not move its data folder to the Trash.',
      ),
    );
    helper.reply('prepare_uninstall', {
      'integrations': ['codex_hook'],
      'data_directory_basename': 'saqlume',
      'service_management_owned_by_ui': true,
    });
    await openSettings(tester);

    await reveal(tester, find.text('Remove saqlume from this Mac'));
    await tester.tap(find.text('Remove saqlume from this Mac'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move data and caches to the Trash'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    await helper.breakConnection();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();

    final methods = host.calls.map((call) => call.method);
    expect(methods, contains('trashLocalData'));
    expect(methods, isNot(contains('trashApp')));
    expect(methods, isNot(contains('quit')));
    expect(
      find.textContaining('could not move its data folder'),
      findsOneWidget,
    );
  });

  testWidgets('a refused step stops the removal instead of calling it done', (
    tester,
  ) async {
    helper.reply('prepare_uninstall', {
      'integrations': ['codex_hook', 'claude_hook', 'telegram'],
      'data_directory_basename': 'saqlume',
      'service_management_owned_by_ui': true,
    });
    helper.refuse(
      'remove_integrations',
      code: 'hook_not_removed',
      message: 'The Codex hook could not be removed.',
    );
    await openSettings(tester);

    await reveal(tester, find.text('Remove saqlume from this Mac'));
    await tester.tap(find.text('Remove saqlume from this Mac'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Move data and caches to the Trash'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();

    expect(
      helper.requests.map((request) => request.type),
      isNot(contains('shutdown')),
      reason: 'a step that refused does not let the next one run',
    );
    expect(
      host.calls.map((call) => call.method),
      isNot(contains('trashLocalData')),
      reason: 'nothing was removed, so there is nothing to take away',
    );
    expect(
      host.calls.map((call) => call.method),
      isNot(anyOf(contains('trashApp'), contains('quit'))),
      reason: 'the app stays, to try the removal with again',
    );
    expect(find.text('The Codex hook could not be removed.'), findsOneWidget);
  });

  testWidgets('hands the bind command over ready to paste', (tester) async {
    // Thirty-five characters of hex in a sentence that could not be selected:
    // the only way into Telegram was to copy it off the screen by eye.
    final copied = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );
    helper.reply('begin_binding', {
      'display_code': 'A1B2C3D4-E5F60718-293A4B5C-6D7E8F90',
      'expires_at': '2026-08-24T09:10:00.000Z',
    });
    await openSettings(tester);

    await reveal(tester, find.text('Link a chat'));
    await tester.tap(find.text('Link a chat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy command'));
    await tester.pumpAndSettle();

    expect(copied, ['/bind A1B2C3D4-E5F60718-293A4B5C-6D7E8F90']);
  });

  group('updates', () {
    const at = '2026-08-20T00:00:00Z';

    Finder check() => find.widgetWithText(OutlinedButton, 'Check now');

    Future<void> openWith(
      WidgetTester tester,
      Map<String, Object?>? updates,
    ) async {
      await openSettings(tester);
      helper.publish(snapshotJson(updates: updates));
      await tester.pumpAndSettle();
      await reveal(tester, find.text('Check now'));
    }

    testWidgets('say the version before anything was asked', (tester) async {
      await openWith(tester, updatesJson());
      expect(find.text('You have version 0.6.0.'), findsOneWidget);
      expect(find.text('Open the release page'), findsNothing);
    });

    testWidgets('say what the last look found, and when', (tester) async {
      await openWith(tester, updatesJson(checkedAt: at));
      expect(
        find.textContaining('You have the latest version, 0.6.0. Checked: '),
        findsOneWidget,
      );
      // Put away over the consoles, it is still said here.
      helper.publish(
        snapshotJson(
          updates: updatesJson(checkedAt: at, newer: '0.6.1', dismissed: true),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Version 0.6.1 is out, you have 0.6.0. Checked: '),
        findsOneWidget,
      );
      expect(find.text('Open the release page'), findsOneWidget);
    });

    testWidgets('are asked for once while the answer is on its way', (
      tester,
    ) async {
      helper
        ..reply('check_for_updates', {'state': 'current'})
        ..hold('check_for_updates');
      await openWith(tester, updatesJson());
      await tester.tap(check());
      await tester.pump();
      expect(tester.widget<OutlinedButton>(check()).onPressed, isNull);

      helper.letGo('check_for_updates');
      await tester.pumpAndSettle();
      expect(tester.widget<OutlinedButton>(check()).onPressed, isNotNull);
    });

    for (final (code, said) in [
      ('release_feed_empty', 'GitHub has no releases of saqlume yet.'),
      (
        'release_feed_unreachable',
        'GitHub could not be reached. Check your connection and try again.',
      ),
      (
        'release_feed_http_status',
        'GitHub answered with an error. Try again later.',
      ),
    ]) {
      testWidgets('refused with $code are told beside the button', (
        tester,
      ) async {
        helper.refuse(
          'check_for_updates',
          code: code,
          message: 'The GitHub release feed returned HTTP status 404.',
        );
        await openWith(tester, updatesJson());
        await tester.tap(check());
        await tester.pumpAndSettle();
        // The version stays said: a look that failed takes no news away.
        expect(find.text('You have version 0.6.0.'), findsOneWidget);
        expect(
          tester.getCenter(find.text(said)).dy,
          tester.getCenter(check()).dy,
        );
        expect(find.textContaining('HTTP status'), findsNothing);

        // GitHub answered since: the refusal is old news.
        helper.publish(snapshotJson(updates: updatesJson(checkedAt: at)));
        await tester.pumpAndSettle();
        expect(find.text(said), findsNothing);
        expect(
          find.textContaining('You have the latest version, 0.6.0. Checked: '),
          findsOneWidget,
        );
      });
    }

    testWidgets('refused after a release was found still name it', (
      tester,
    ) async {
      helper.refuse(
        'check_for_updates',
        code: 'release_feed_unreachable',
        message: 'The GitHub release feed could not be reached.',
      );
      await openWith(
        tester,
        updatesJson(checkedAt: at, newer: '0.6.1', dismissed: true),
      );
      await tester.tap(check());
      await tester.pumpAndSettle();
      expect(find.textContaining('GitHub could not be reached.'), findsOne);
      expect(
        find.textContaining('Version 0.6.1 is out, you have 0.6.0. Checked: '),
        findsOneWidget,
      );
      expect(find.text('Open the release page'), findsOneWidget);
    });

    testWidgets('of a build with nowhere to ask say so', (tester) async {
      helper.reply('check_for_updates', {'state': 'unavailable'});
      await openWith(tester, updatesJson());
      await tester.tap(check());
      await tester.pumpAndSettle();
      expect(
        find.text('This build has no release feed to check.'),
        findsOneWidget,
      );
      expect(find.text('You have version 0.6.0.'), findsOneWidget);
    });
  });

  /// The page alone, with nothing of the app around it.
  Future<void> pumpPage(
    WidgetTester tester, {
    CodeEditors? codeEditors,
    WindowController? window,
    Future<List<MonospaceFont>> Function()? monospaceFonts,
  }) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    if (window == null) {
      window = WindowController(memory: ListMemory());
      addTearDown(window.dispose);
    }
    final controller = AppController(
      client: HelperClient(
        transport: helper,
        delay: helper.waitBeforeReconnect,
      ),
      clock: () => DateTime.parse(fixedCapturedAt),
      ticker: noTicker,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: localizationDelegates,
        home: SettingsPage(
          controller: controller,
          window: window,
          launches: caseLaunches(),
          chooseFolder: chooseNoFolder,
          codeEditors: codeEditors,
          monospaceFonts: monospaceFonts ?? () async => const [],
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('the console font is chosen among the Mac\'s monospaced ones '
      'and taken back to the default', (tester) async {
    final window = WindowController(memory: ListMemory());
    addTearDown(window.dispose);
    await pumpPage(
      tester,
      window: window,
      monospaceFonts: () async => [_jetBrains, _menlo],
    );
    final choice = find.byKey(const Key('console-font-choice'));
    expect(choice, findsOneWidget);
    expect(find.text('Default (Menlo)'), findsOneWidget);

    await tester.ensureVisible(choice);
    await tester.tap(choice);
    await tester.pumpAndSettle();
    await tester.tap(find.text('JetBrains Mono').last);
    await tester.pumpAndSettle();

    expect(window.layout.consoleFont, 'JetBrains Mono');

    await tester.tap(choice);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Default (Menlo)').last);
    await tester.pumpAndSettle();

    expect(window.layout.consoleFont, isNull);
  });

  testWidgets("the weight is chosen among the font's faces, and a font "
      'without it goes back to regular', (tester) async {
    final window = WindowController(memory: ListMemory())
      ..setConsoleFont('JetBrains Mono');
    addTearDown(window.dispose);
    await pumpPage(
      tester,
      window: window,
      monospaceFonts: () async => [_jetBrains, _menlo],
    );
    final weight = find.byKey(const Key('console-weight-choice'));
    expect(weight, findsOneWidget);

    await tester.ensureVisible(weight);
    await tester.tap(weight);
    await tester.pumpAndSettle();
    expect(find.text('Thin'), findsWidgets);
    expect(find.text('ExtraBold'), findsWidgets);
    await tester.tap(find.text('Light').last);
    await tester.pumpAndSettle();

    expect(window.layout.consoleWeight, 300);

    final font = find.byKey(const Key('console-font-choice'));
    await tester.tap(font);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Default (Menlo)').last);
    await tester.pumpAndSettle();

    expect(window.layout.consoleFont, isNull);
    expect(window.layout.consoleWeight, isNull);

    await tester.tap(weight);
    await tester.pumpAndSettle();
    expect(find.text('Thin'), findsNothing);
    await tester.tap(find.text('Bold').last);
    await tester.pumpAndSettle();

    expect(window.layout.consoleWeight, 700);
  });

  testWidgets("bold is chosen among the font's faces, three steps up until "
      'chosen, and a font without it goes back to three steps', (tester) async {
    final window = WindowController(memory: ListMemory())
      ..setConsoleFont('JetBrains Mono');
    addTearDown(window.dispose);
    await pumpPage(
      tester,
      window: window,
      monospaceFonts: () async => [_jetBrains, _menlo],
    );
    final bold = find.byKey(const Key('console-bold-choice'));
    expect(bold, findsOneWidget);
    // The word stands beside the menu, not in its every value.
    expect(find.text('Bold:'), findsOneWidget);
    expect(
      find.descendant(of: bold, matching: find.text('Three steps up')),
      findsOneWidget,
    );

    await tester.ensureVisible(bold);
    await tester.tap(bold);
    await tester.pumpAndSettle();
    expect(find.text('Thin'), findsWidgets);
    expect(find.textContaining('Bold: '), findsNothing);
    await tester.tap(find.text('ExtraBold').last);
    await tester.pumpAndSettle();

    expect(window.layout.consoleBold, 800);
    expect(window.layout.consoleWeight, isNull);

    final font = find.byKey(const Key('console-font-choice'));
    await tester.tap(font);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Default (Menlo)').last);
    await tester.pumpAndSettle();

    expect(window.layout.consoleBold, isNull);

    await tester.tap(bold);
    await tester.pumpAndSettle();
    expect(find.text('ExtraBold'), findsNothing);
    await tester.tap(find.text('Bold').last);
    await tester.pumpAndSettle();

    expect(window.layout.consoleBold, 700);

    await tester.tap(bold);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Three steps up').last);
    await tester.pumpAndSettle();

    expect(window.layout.consoleBold, isNull);
  });

  testWidgets('a console font no longer on the Mac stays named until changed', (
    tester,
  ) async {
    final window = WindowController(memory: ListMemory())
      ..setConsoleFont('Gone Mono');
    addTearDown(window.dispose);
    await pumpPage(
      tester,
      window: window,
      monospaceFonts: () async => [_menlo],
    );

    expect(find.text('Gone Mono'), findsOneWidget);
    expect(window.layout.consoleFont, 'Gone Mono');
  });

  /// `docs/records/2026-10-24-open-in-editor-design.md`: Settings is where
  /// a remembered editor is changed or taken back.
  testWidgets('the code editor is picked here, or asked for each time', (
    tester,
  ) async {
    String? remembered = 'antigravity-ide';
    final editors = CodeEditors(
      remembered: () => remembered,
      remember: (id) => remembered = id,
      find: () async => const [
        CodeEditor(
          id: 'vscode',
          name: 'Visual Studio Code',
          app: '/Applications/Visual Studio Code.app',
        ),
        CodeEditor(
          id: 'antigravity-ide',
          name: 'Antigravity IDE',
          app: '/Applications/Antigravity IDE.app',
        ),
      ],
      open: (_, _, {line, column}) async => true,
    );
    await pumpPage(tester, codeEditors: editors);
    final choice = find.byKey(const Key('code-editor-choice'));
    final segments = tester.widget<DesktopSegments<String>>(choice);

    expect(segments.selected, {'antigravity-ide'});
    await tester.tap(
      find.descendant(of: choice, matching: find.text('Visual Studio Code')),
    );
    await tester.pumpAndSettle();
    expect(remembered, 'vscode');
    await tester.tap(
      find.descendant(of: choice, matching: find.text('Ask each time')),
    );
    await tester.pumpAndSettle();
    expect(remembered, isNull);
  });

  testWidgets('a Mac with no code editor says so', (tester) async {
    await pumpPage(tester);

    expect(find.text('None of these editors is on this Mac.'), findsOneWidget);
  });

  // Task 9 of the tracker stages: «Настройки → Трекер» of
  // `docs/records/2026-11-30-tracker-stages-design.md`, «Окно».
  group('the workflow card', () {
    const user = '/Users/owner/Library/Application Support/Saqlume/workflow.md';
    const standard =
        '/Users/owner/Library/Application Support/Saqlume/workflow-standard.md';

    Map<String, Object?> files({
      String origin = 'standard',
      bool own = false,
      Map<String, Object?>? problem,
      bool newer = false,
      String? path,
      bool extending = false,
      String? base,
      String? outdated,
      int warnings = 0,
    }) => {
      'origin': origin,
      'base': base,
      'outdated': outdated,
      'files': [
        {
          'origin': 'user',
          'path': user,
          'exists': own,
          'extends': extending,
          'version': null,
          'problem': problem,
          'warnings': [
            for (var n = 1; n <= warnings; n++)
              {'line': n, 'message': 'The base has no stage s$n.'},
          ],
        },
        {
          'origin': 'standard',
          'path': standard,
          'exists': true,
          'version': 1,
          'problem': null,
          'warnings': <Object?>[],
        },
      ],
      'standard_is_newer': newer,
      'path': ?path,
    };

    /// The actions the card asked of `tracker_workflow`, with their scope.
    List<String> actions() => [
      for (final request in helper.requests)
        if (request.type == 'tracker_workflow')
          [request.payload['action'], ?request.payload['scope']].join(' '),
    ];

    /// The settings page alone, its helper connected and refusing what the
    /// helper's decoding refuses; answers the files the card opened, each
    /// as `view <path>` or `edit <path>`: looked at in a tab or edited in
    /// the code editor (task 77). [editFile] stands in for the editing when
    /// given.
    Future<List<String>> pumpCard(
      WidgetTester tester, {
      Future<void> Function(String path)? editFile,
    }) async {
      refuseWorkflowShapesTheHelperRefuses(helper);
      tester.view.physicalSize = const Size(1400, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final window = WindowController(memory: ListMemory());
      addTearDown(window.dispose);
      final controller = AppController(
        client: HelperClient(
          transport: helper,
          delay: helper.waitBeforeReconnect,
        ),
        clock: () => DateTime.parse(fixedCapturedAt),
        ticker: noTicker,
      );
      addTearDown(controller.dispose);
      await tester.runAsync(() async {
        await controller.start();
        await pumpEventQueue();
      });
      final opened = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: localizationDelegates,
          home: SettingsPage(
            controller: controller,
            window: window,
            launches: caseLaunches(),
            chooseFolder: chooseNoFolder,
            monospaceFonts: () async => const [],
            viewFile: (path) async {
              opened.add('view $path');
              return true;
            },
            editFile: editFile ?? (path) async => opened.add('edit $path'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Tracker workflow'));
      await tester.pumpAndSettle();
      return opened;
    }

    /// A snapshot with the workflow [mark], and the answers it sets going:
    /// the connection was made outside the fake clock.
    Future<void> publishMark(WidgetTester tester, int mark) async {
      helper.publish({...snapshotJson(), 'tracker_workflow_mark': mark});
      for (var turn = 0; turn < 3; turn++) {
        await tester.runAsync(pumpEventQueue);
        await tester.pumpAndSettle();
      }
    }

    Future<void> press(WidgetTester tester, String label) async {
      await tester.ensureVisible(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    testWidgets('says the standard applies, makes the owner\'s own to edit '
        'and shows the standard', (tester) async {
      helper.replyBy(
        'tracker_workflow',
        (payload) => switch (payload['action']) {
          'edit_user' => files(origin: 'user', own: true, path: user),
          'show_standard' => files(origin: 'user', own: true, path: standard),
          _ => files(),
        },
      );
      final opened = await pumpCard(tester);

      expect(find.text('Workflow: standard'), findsOneWidget);
      expect(find.text('Restore the standard…'), findsNothing);

      await press(tester, 'Edit');
      expect(opened, ['edit $user']);
      expect(find.text('Workflow: your own'), findsOneWidget);
      expect(find.text('Restore the standard…'), findsOneWidget);

      await press(tester, 'View the standard');
      expect(opened, ['edit $user', 'view $standard']);
      expect(actions(), ['describe', 'edit_user', 'show_standard']);
      // Settings work without a project.
      expect(
        helper.requests
            .where((request) => request.type == 'tracker_workflow')
            .where((request) => request.payload.containsKey('project')),
        isEmpty,
      );
    });

    testWidgets('makes an addition by Edit and a full copy by its own press', (
      tester,
    ) async {
      helper.replyBy(
        'tracker_workflow',
        (payload) => switch (payload['action']) {
          'edit_user' => files(
            origin: 'user',
            own: true,
            extending: true,
            base: 'standard',
            path: user,
          ),
          'copy_user' => files(origin: 'user', own: true, path: user),
          _ => files(),
        },
      );
      final opened = await pumpCard(tester);
      expect(find.text('Make a full copy'), findsOneWidget);

      await press(tester, 'Edit');
      expect(opened, ['edit $user']);
      // The own file exists now: a full copy is no longer offered.
      expect(find.text('Make a full copy'), findsNothing);

      helper.replyBy(
        'tracker_workflow',
        (payload) => switch (payload['action']) {
          'copy_user' => files(origin: 'user', own: true, path: user),
          _ => files(),
        },
      );
      await publishMark(tester, 1);
      await press(tester, 'Make a full copy');
      expect(opened, ['edit $user', 'edit $user']);
      expect(actions(), ['describe', 'edit_user', 'describe', 'copy_user']);
      expect(find.text('Workflow: your own'), findsOneWidget);
    });

    testWidgets('says the owner\'s own is an addition to the standard', (
      tester,
    ) async {
      helper.reply(
        'tracker_workflow',
        files(origin: 'user', own: true, extending: true, base: 'standard'),
      );
      await pumpCard(tester);

      expect(
        find.text('Workflow: your own, an addition to the standard'),
        findsOneWidget,
      );
      expect(find.text('Workflow: your own'), findsNothing);
      expect(find.text('Make a full copy'), findsNothing);
    });

    testWidgets('views what applies', (tester) async {
      helper.replyBy(
        'tracker_workflow',
        (payload) => switch (payload['action']) {
          'show_effective' => files(
            origin: 'user',
            own: true,
            path: '$user.effective',
          ),
          _ => files(origin: 'user', own: true),
        },
      );
      final opened = await pumpCard(tester);

      await press(tester, 'View what applies');

      expect(opened, ['view $user.effective']);
      expect(actions(), ['describe', 'show_effective']);
    });

    testWidgets('restores the standard only after asking', (tester) async {
      helper.replyBy(
        'tracker_workflow',
        (payload) => switch (payload['action']) {
          'reset_user' => files(),
          _ => files(origin: 'user', own: true),
        },
      );
      await pumpCard(tester);
      expect(find.text('Workflow: your own'), findsOneWidget);

      await press(tester, 'Restore the standard…');
      expect(find.text('Restore the standard workflow?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(actions(), ['describe']);

      await press(tester, 'Restore the standard…');
      await tester.tap(find.byKey(const Key('tracker-workflow-confirm')));
      await tester.pumpAndSettle();
      expect(actions(), ['describe', 'reset_user']);
      expect(find.text('Workflow: standard'), findsOneWidget);
      expect(find.text('Restore the standard…'), findsNothing);
    });

    testWidgets('says why a broken file is not used, with its line', (
      tester,
    ) async {
      helper.reply(
        'tracker_workflow',
        files(
          own: true,
          problem: {'line': 3, 'message': 'Two stages have the key build.'},
        ),
      );
      await pumpCard(tester);

      expect(find.text('Workflow: standard'), findsOneWidget);
      expect(
        find.text(
          'Your workflow.md is not used. Line 3: Two stages have the key '
          'build.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('a newer standard is told, shown and taken after asking', (
      tester,
    ) async {
      helper.replyBy(
        'tracker_workflow',
        (payload) => switch (payload['action']) {
          'show_standard' => files(
            origin: 'user',
            own: true,
            newer: true,
            path: standard,
          ),
          'replace_with_standard' => files(origin: 'user', own: true),
          _ => files(origin: 'user', own: true, newer: true),
        },
      );
      final opened = await pumpCard(tester);
      expect(
        find.text('A new version of the standard workflow is out.'),
        findsOneWidget,
      );

      await press(tester, 'View');
      expect(opened, ['view $standard']);

      await press(tester, 'Replace with the standard…');
      expect(find.text('Replace with the standard workflow?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('tracker-workflow-confirm')));
      await tester.pumpAndSettle();

      expect(actions(), [
        'describe',
        'show_standard',
        'replace_with_standard user',
      ]);
      expect(
        find.text('A new version of the standard workflow is out.'),
        findsNothing,
      );
    });

    testWidgets('the warnings of an addition show under the problems', (
      tester,
    ) async {
      helper.reply(
        'tracker_workflow',
        files(
          origin: 'user',
          own: true,
          extending: true,
          base: 'standard',
          warnings: 2,
        ),
      );
      await pumpCard(tester);

      expect(
        find.text('Your workflow.md, line 1: The base has no stage s1.'),
        findsOneWidget,
      );
      expect(
        find.text('Your workflow.md, line 2: The base has no stage s2.'),
        findsOneWidget,
      );
      expect(find.textContaining('and 0 more'), findsNothing);
    });

    // Task 424: a file of types comes after the workflow file of its level,
    // named in its folder; what is wrong in it shows as a workflow file's
    // does, and it is not taken for the workflow file of its level.
    testWidgets('a file of types shows its warnings and its problem', (
      tester,
    ) async {
      final answer = files();
      (answer['files']! as List<Map<String, Object?>>).insertAll(1, [
        {
          'origin': 'user',
          'path':
              '/Users/owner/Library/Application Support/Saqlume/types/post.md',
          'name': 'types/post.md',
          'exists': true,
          'extends': false,
          'version': null,
          'problem': null,
          'warnings': [
            {
              'line': 1,
              'message':
                  '"nosuch" is not a sign of the set; the default sign is '
                  'drawn.',
            },
          ],
        },
        {
          'origin': 'user',
          'path':
              '/Users/owner/Library/Application Support/Saqlume/types/idea.md',
          'name': 'types/idea.md',
          'exists': true,
          'extends': false,
          'version': null,
          'problem': {'line': 2, 'message': 'The last stage is no gate.'},
          'warnings': <Object?>[],
        },
      ]);
      helper.reply('tracker_workflow', answer);
      await pumpCard(tester);

      expect(
        find.text(
          'Your types/post.md, line 1: "nosuch" is not a sign of the set; '
          'the default sign is drawn.',
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          'Your types/idea.md is not used. Line 2: The last stage is no gate.',
        ),
        findsOneWidget,
      );
      // No workflow file of your own: the copy is still offered.
      expect(find.text('Make a full copy'), findsOneWidget);
      expect(find.text('Restore the standard…'), findsNothing);
    });

    testWidgets('more than five warnings show five and count the rest', (
      tester,
    ) async {
      helper.reply(
        'tracker_workflow',
        files(
          origin: 'user',
          own: true,
          extending: true,
          base: 'standard',
          warnings: 7,
        ),
      );
      await pumpCard(tester);

      for (var n = 1; n <= 5; n++) {
        expect(
          find.text('Your workflow.md, line $n: The base has no stage s$n.'),
          findsOneWidget,
        );
      }
      expect(find.textContaining('stage s6'), findsNothing);
      expect(find.text('…and 2 more'), findsOneWidget);
    });

    testWidgets('a copy refused over a file of your own says it is yours', (
      tester,
    ) async {
      helper
        ..reply('tracker_workflow', files())
        ..refuseIf(
          'tracker_workflow',
          (payload) => payload['action'] == 'copy_user',
          code: 'tracker_exists',
          message: 'This project has its own workflow already.',
        );
      await pumpCard(tester);

      await press(tester, 'Make a full copy');

      expect(
        find.text(
          'The workflow did not change: you already have your own workflow.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('a refusal stays on the card as a line', (tester) async {
      helper
        ..reply('tracker_workflow', files(origin: 'user', own: true))
        ..refuseIf(
          'tracker_workflow',
          (payload) => payload['action'] == 'reset_user',
          code: 'tracker_write_failed',
          message: 'saqlume could not change the workflow file: no room.',
        );
      await pumpCard(tester);

      await press(tester, 'Restore the standard…');
      await tester.tap(find.byKey(const Key('tracker-workflow-confirm')));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'The workflow did not change: nothing could be written to the '
          'disk. Check that the folder can be written to and that the disk '
          'has room, and try again.',
        ),
        findsOneWidget,
      );
      expect(find.text('Workflow: your own'), findsOneWidget);
    });

    // Fix round 1: «Изменить → editor → back» showed «your own» with no
    // line while the tracker had fallen back to the standard.
    testWidgets('an edit in the editor shows when the workflow mark moves', (
      tester,
    ) async {
      var broken = false;
      helper.replyBy(
        'tracker_workflow',
        (payload) => switch ((payload['action'], broken)) {
          ('edit_user', _) => files(origin: 'user', own: true, path: user),
          (_, false) => files(origin: 'user', own: true),
          (_, true) => files(
            own: true,
            problem: {'line': 4, 'message': 'The stage has no name.'},
          ),
        },
      );
      final opened = await pumpCard(tester);
      await press(tester, 'Edit');
      expect(opened, ['edit $user']);
      expect(find.text('Workflow: your own'), findsOneWidget);

      broken = true;
      await publishMark(tester, 1);

      expect(actions(), ['describe', 'edit_user', 'describe']);
      expect(find.text('Workflow: standard'), findsOneWidget);
      expect(
        find.text(
          'Your workflow.md is not used. Line 4: The stage has no name.',
        ),
        findsOneWidget,
      );

      // A snapshot whose mark stayed reads nothing again.
      await publishMark(tester, 1);
      expect(actions(), ['describe', 'edit_user', 'describe']);
    });

    // Fix round 2: the line of a read that failed stayed beside the state
    // a later read brought.
    testWidgets('a read that goes through takes away a failed read\'s line', (
      tester,
    ) async {
      var failing = true;
      helper
        ..reply('tracker_workflow', files(origin: 'user', own: true))
        ..refuseIf(
          'tracker_workflow',
          (payload) => failing,
          code: 'internal_error',
          message: 'the disk is busy',
        );
      await pumpCard(tester);
      expect(
        find.textContaining('The workflow files could not be read: '),
        findsOneWidget,
      );

      failing = false;
      await publishMark(tester, 1);

      expect(actions(), ['describe', 'describe']);
      expect(find.text('Workflow: your own'), findsOneWidget);
      expect(
        find.textContaining('The workflow files could not be read: '),
        findsNothing,
      );
    });

    testWidgets('a press\'s refusal outlives a read that goes through', (
      tester,
    ) async {
      helper
        ..reply('tracker_workflow', files(origin: 'user', own: true))
        ..refuseIf(
          'tracker_workflow',
          (payload) => payload['action'] == 'reset_user',
          code: 'tracker_write_failed',
          message: 'saqlume could not change the workflow file: no room.',
        );
      await pumpCard(tester);
      await press(tester, 'Restore the standard…');
      await tester.tap(find.byKey(const Key('tracker-workflow-confirm')));
      await tester.pumpAndSettle();

      await publishMark(tester, 1);

      expect(actions(), ['describe', 'reset_user', 'describe']);
      expect(
        find.text(
          'The workflow did not change: nothing could be written to the '
          'disk. Check that the folder can be written to and that the disk '
          'has room, and try again.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('a file that did not open is not a refused change', (
      tester,
    ) async {
      helper.replyBy(
        'tracker_workflow',
        (payload) => switch (payload['action']) {
          'edit_user' => files(origin: 'user', own: true, path: user),
          _ => files(),
        },
      );
      await pumpCard(
        tester,
        editFile: (_) async => throw const FileSystemException('no editor'),
      );

      await press(tester, 'Edit');

      expect(find.text('Workflow: your own'), findsOneWidget);
      expect(find.textContaining('did not change'), findsNothing);
      expect(find.textContaining('The file did not open: '), findsOneWidget);
    });
  });
}

const MonospaceFont _menlo = (
  family: 'Menlo',
  faces: [(weight: 400, name: 'Regular'), (weight: 700, name: 'Bold')],
);

const MonospaceFont _jetBrains = (
  family: 'JetBrains Mono',
  faces: [
    (weight: 100, name: 'Thin'),
    (weight: 300, name: 'Light'),
    (weight: 400, name: 'Regular'),
    (weight: 700, name: 'Bold'),
    (weight: 800, name: 'ExtraBold'),
  ],
);
