import 'dart:async';
import 'dart:io' show FileSystemException;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/core/model/agent_session.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/launch/launch_login.dart';
import 'package:saqlume/launch/new_session_dialog.dart';
import 'package:saqlume/tracker/tracker_model.dart';

const _home = '/Users/owner';
const _c1 = LaunchLogin(directory: '$_home/.claude-auth-1');
const _c2 = LaunchLogin(directory: '$_home/.claude-auth-2');
const _c3 = LaunchLogin(directory: '$_home/.claude-auth-3', hidden: true);
const _logins = [_c1, _c2, LaunchLogin.shared];

void main() {
  late Future<NewSessionChoice?> answer;

  /// The dialog over a page, asking [logins] with [preselected] chosen and
  /// [name] in the field; [answer] is what it gives back.
  Future<void> open(
    WidgetTester tester, {
    List<LaunchLogin> logins = _logins,
    LaunchLogin? preselected,
    String name = 'saqlume',
    List<AgentVendor> agents = const [],
    AgentVendor agent = AgentVendor.claude,
    TrackerMode? mode,
    String? subject,
    TrackerCycleKind kind = TrackerCycleKind.task,
    bool untrusted = false,
    Future<bool> Function()? trust,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: localizationDelegates,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => answer = showNewSessionDialog(
                context,
                NewSessionAsk(
                  folder: '~/work/saqlume',
                  agents: agents,
                  agent: agent,
                  logins: logins,
                  preselected: preselected,
                  name: name,
                  mode: mode,
                  subject: subject,
                  kind: kind,
                  untrusted: untrusted,
                  trust: trust,
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  /// What the dialog gave back, once it is gone: one that stays fails here
  /// rather than waiting for an answer that never comes.
  Future<NewSessionChoice?> answered() {
    expect(find.byType(AlertDialog), findsNothing);
    return answer;
  }

  Finder login(LaunchLogin login) =>
      find.byKey(Key('new-session-login-${login.key}'));

  final start = find.byKey(const Key('new-session-start'));
  final field = find.byKey(const Key('new-session-name'));

  bool startable(WidgetTester tester) =>
      tester.widget<FilledButton>(start).onPressed != null;

  /// Which logins the row shows chosen, in its order.
  List<bool> chosenOnRow(WidgetTester tester) =>
      tester.widget<ToggleButtons>(find.byType(ToggleButtons)).isSelected;

  /// A press with the mouse, as on the Mac: a touch outside the field would
  /// take its focus away.
  Future<void> click(WidgetTester tester, Finder finder) async {
    await tester.tap(finder, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
  }

  testWidgets('without a mode in the ask there is no mode row', (tester) async {
    await open(tester, logins: const [], preselected: _c1);

    expect(find.byKey(const Key('new-session-mode-auto')), findsNothing);
    await click(tester, start);
    expect((await answered())?.mode, isNull);
  });

  testWidgets('a mode row starts on the mode asked and answers the one '
      'chosen', (tester) async {
    await open(
      tester,
      logins: const [],
      preselected: _c1,
      mode: TrackerMode.interactive,
      subject: 'Payments',
      kind: TrackerCycleKind.epic,
    );

    expect(
      find.text('New session for epic \u201cPayments\u201d'),
      findsOneWidget,
    );
    expect(find.text('With me'), findsOneWidget);
    expect(find.text('On its own'), findsOneWidget);
    expect(chosenOnRow(tester), [true, false]);

    await click(tester, find.byKey(const Key('new-session-mode-auto')));
    await click(tester, start);
    expect((await answered())?.mode, TrackerMode.auto);
  });

  testWidgets('a release is named a release in the title, in both '
      'languages', (tester) async {
    await open(
      tester,
      logins: const [],
      preselected: _c1,
      mode: TrackerMode.interactive,
      subject: '0.6',
      kind: TrackerCycleKind.release,
    );

    expect(find.text('New session for release “0.6”'), findsOneWidget);
    expect(find.textContaining('epic'), findsNothing);
    expect(
      lookupAppLocalizations(const Locale('ru'))
          .newSessionTitleForRelease('0.6'),
      'Новая сессия для выпуска «0.6»',
    );
  });

  testWidgets('a hint under the mode row says what the chosen mode means', (
    tester,
  ) async {
    await open(
      tester,
      logins: const [],
      preselected: _c1,
      mode: TrackerMode.interactive,
    );

    // Task 78 of the tracker: the modes are said by the gates of the
    // workflow, as README says them, not by the plan and the verdicts of
    // before the stages; no stage is named, a project's own workflow may
    // have none of them.
    final hint = find.byKey(const Key('new-session-mode-hint'));
    expect(tester.widget<Text>(hint).data, 'Waits for you at every gate');
    await click(tester, find.byKey(const Key('new-session-mode-auto')));
    expect(
      tester.widget<Text>(hint).data,
      'Passes the gates in between, waits for you only at the last',
    );
    await click(tester, find.byKey(const Key('new-session-mode-interactive')));
    expect(tester.widget<Text>(hint).data, 'Waits for you at every gate');

    final ru = lookupAppLocalizations(const Locale('ru'));
    expect(ru.newSessionModeInteractiveHint, 'Ждёт тебя у каждых ворот');
    // One line in the dialog's 420 points, as the other: «…проходит сама,
    // ждёт тебя только у последних» took 460 in the system font and moved
    // the name's field a line down on each switch; no gender either
    // (review of task 78, finding 7).
    expect(
      ru.newSessionModeAutoHint,
      'Проходит промежуточные ворота, ждёт тебя у последних',
    );
  });

  testWidgets('a task\'s dialog has its own heading and the mode row', (
    tester,
  ) async {
    await open(
      tester,
      logins: const [],
      preselected: _c1,
      mode: TrackerMode.auto,
      subject: 'Fix it',
    );

    expect(
      find.text('New session for task \u201cFix it\u201d'),
      findsOneWidget,
    );
    expect(chosenOnRow(tester), [false, true]);
    await click(tester, start);
    expect((await answered())?.mode, TrackerMode.auto);
  });

  testWidgets('a mode row left alone answers interactive', (tester) async {
    await open(
      tester,
      logins: const [],
      preselected: _c1,
      mode: TrackerMode.interactive,
    );

    await click(tester, start);
    expect((await answered())?.mode, TrackerMode.interactive);
  });

  testWidgets('shows its folder as it is given', (tester) async {
    await open(tester, preselected: _c1);

    expect(find.text('~/work/saqlume'), findsOneWidget);
  });

  /// «Строки нет, когда показан один вход: выбирать нечего.»
  group('a folder Claude Code does not trust', () {
    final warning = find.byKey(const Key('new-session-untrusted'));

    final press = find.byKey(const Key('new-session-trust'));
    final failed = find.byKey(const Key('new-session-trust-failed'));
    final trusted = find.byKey(const Key('new-session-trusted'));

    testWidgets('is told under the folder, and «Start» still starts', (
      tester,
    ) async {
      await open(
        tester,
        preselected: _c1,
        untrusted: true,
        trust: () async => true,
      );

      expect(
        find.text(
          'Claude Code does not trust this folder yet and will ask in the '
          'console whether to trust it. Without that trust the session will '
          'not start.',
        ),
        findsOneWidget,
      );
      expect(find.text('Trust this folder'), findsOneWidget);
      expect(
        tester.getRect(press).top,
        greaterThanOrEqualTo(tester.getRect(warning).bottom),
      );
      expect(
        tester.getRect(warning).top,
        greaterThanOrEqualTo(
          tester.getRect(find.byKey(const Key('new-session-folder'))).bottom,
        ),
      );
      expect(startable(tester), isTrue);
    });

    testWidgets('is not told for codex, nor for a folder trusted', (
      tester,
    ) async {
      await open(
        tester,
        agents: const [AgentVendor.claude, AgentVendor.codex],
        preselected: _c1,
        untrusted: true,
      );
      expect(warning, findsOneWidget);

      await click(tester, find.byKey(const Key('new-session-agent-codex')));
      expect(warning, findsNothing);
      // Closed first: a press on «open» under it would open nothing, and
      // the dialog asked about would still be this one.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);

      await open(tester, preselected: _c1);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(warning, findsNothing);
      expect(press, findsNothing);
    });

    // The owner's #206: running `claude` in each new folder by hand is slow.
    testWidgets('«Trust this folder» writes the trust, and the warning gives '
        'way to a word that it is done', (tester) async {
      final written = Completer<bool>();
      var presses = 0;
      await open(
        tester,
        preselected: _c1,
        untrusted: true,
        trust: () {
          presses++;
          return written.future;
        },
      );

      await click(tester, press);
      expect(presses, 1);
      // While it writes, a second press writes nothing more.
      expect(tester.widget<OutlinedButton>(press).onPressed, isNull);
      expect(tester.testTextInput.isVisible, isTrue);
      expect(warning, findsOneWidget);

      written.complete(true);
      await tester.pumpAndSettle();
      expect(warning, findsNothing);
      expect(press, findsNothing);
      expect(find.text('Claude Code now trusts this folder.'), findsOneWidget);
      expect(trusted, findsOneWidget);
      expect(startable(tester), isTrue);
    });

    testWidgets('a write that failed says so, and may be pressed again', (
      tester,
    ) async {
      var answers = [false, true];
      await open(
        tester,
        preselected: _c1,
        untrusted: true,
        trust: () async {
          final answer = answers.first;
          answers = answers.sublist(1);
          return answer;
        },
      );

      await click(tester, press);
      expect(failed, findsOneWidget);
      expect(warning, findsOneWidget);
      expect(tester.widget<OutlinedButton>(press).onPressed, isNotNull);

      await click(tester, press);
      expect(failed, findsNothing);
      expect(trusted, findsOneWidget);
    });

    testWidgets('two presses before the next frame write once', (tester) async {
      final written = Completer<bool>();
      var presses = 0;
      await open(
        tester,
        preselected: _c1,
        untrusted: true,
        trust: () {
          presses++;
          return written.future;
        },
      );

      await tester.tap(press, kind: PointerDeviceKind.mouse);
      await tester.tap(press, kind: PointerDeviceKind.mouse);
      written.complete(true);
      await tester.pumpAndSettle();

      expect(presses, 1);
      expect(trusted, findsOneWidget);
    });

    testWidgets('a write that threw says it failed, and may be pressed '
        'again', (tester) async {
      var presses = 0;
      await open(
        tester,
        preselected: _c1,
        untrusted: true,
        trust: () async {
          presses++;
          if (presses == 1) throw const FileSystemException('gone');
          return true;
        },
      );

      await click(tester, press);
      expect(failed, findsOneWidget);

      await click(tester, press);
      expect(trusted, findsOneWidget);
    });

    testWidgets('a write that broke past an exception leaves the button to '
        'press again', (tester) async {
      var presses = 0;
      await open(
        tester,
        preselected: _c1,
        untrusted: true,
        trust: () async {
          presses++;
          if (presses == 1) throw StateError('broken');
          return true;
        },
      );

      await click(tester, press);
      expect(tester.takeException(), isA<StateError>());
      expect(failed, findsOneWidget);

      await click(tester, press);
      expect(trusted, findsOneWidget);
    });

    testWidgets('closed while it writes, the dialog is told nothing after', (
      tester,
    ) async {
      final written = Completer<bool>();
      await open(
        tester,
        preselected: _c1,
        untrusted: true,
        trust: () => written.future,
      );

      await click(tester, press);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);

      written.complete(true);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('the home is told with nothing to press', (tester) async {
      await open(tester, preselected: _c1, untrusted: true);

      expect(
        find.text(
          'Claude Code keeps no trust of the home folder: here it trusts one '
          'session at a time, and a background session will not wake once '
          'unloaded, if it starts at all. Start the session in a project\'s '
          'folder.',
        ),
        findsOneWidget,
      );
      expect(press, findsNothing);
    });
  });

  testWidgets('with nothing to choose there is no login row', (tester) async {
    await open(tester, logins: const [], preselected: _c3);

    expect(find.byType(ToggleButtons), findsNothing);
    expect(startable(tester), isTrue);
    await click(tester, start);
    final choice = await answered();
    expect((choice?.login, choice?.name), (_c3, 'saqlume'));
  });

  testWidgets('shows the login chosen beforehand chosen', (tester) async {
    await open(tester, preselected: _c2);

    expect(chosenOnRow(tester), [false, true, false]);
    expect(startable(tester), isTrue);
  });

  /// «Пока не выбран ни один, „Запустить“ недоступна.»
  testWidgets('with no login chosen «Start» waits for one', (tester) async {
    await open(tester);

    expect(chosenOnRow(tester), [false, false, false]);
    expect(startable(tester), isFalse);

    await click(tester, login(_c2));
    expect(chosenOnRow(tester), [false, true, false]);
    expect(startable(tester), isTrue);
    await click(tester, start);
    final choice = await answered();
    expect((choice?.login, choice?.name), (_c2, 'saqlume'));
  });

  /// A click on the row takes the focus from the field, and Enter then
  /// starts nothing: the owner picks a login and presses Enter.
  testWidgets('Enter starts after a login is picked with the mouse', (
    tester,
  ) async {
    await open(tester);

    await click(tester, login(_c2));
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    final choice = await answered();
    expect((choice?.login, choice?.name), (_c2, 'saqlume'));
  });

  /// A login that is not on the row could only be launched with unseen.
  testWidgets('a login chosen beforehand but not on the row is not chosen', (
    tester,
  ) async {
    await open(tester, preselected: _c3);

    expect(chosenOnRow(tester), [false, false, false]);
    expect(startable(tester), isFalse);
  });

  testWidgets('the shared login goes by its word', (tester) async {
    await open(tester);

    final words = lookupAppLocalizations(const Locale('en'));
    expect(
      tester.widget<Text>(login(LaunchLogin.shared)).data,
      words.loginShared,
    );
    expect(tester.widget<Text>(login(_c1)).data, 'c1');
  });

  /// «Имя … в фокусе, с выделенным целиком текстом по умолчанию.»
  testWidgets('the name starts selected whole, in focus', (tester) async {
    await open(tester, preselected: _c1, name: 'native-2');

    final text = tester.widget<TextField>(field);
    expect(text.controller!.text, 'native-2');
    expect(
      text.controller!.selection,
      const TextSelection(baseOffset: 0, extentOffset: 8),
    );
    expect(text.focusNode!.hasFocus, isTrue);
  });

  /// «Пустое после обрезки пробелов — „Запустить“ недоступна»; and a name
  /// `claude` could not be told is no name either.
  testWidgets('an empty or unreadable name leaves «Start» unavailable', (
    tester,
  ) async {
    await open(tester, preselected: _c1);

    for (final name in ['', '   ', 'p\tq', 'p q']) {
      await tester.enterText(field, name);
      await tester.pump();
      expect(startable(tester), isFalse, reason: name);
    }
    await tester.enterText(field, ' p ');
    await tester.pump();
    expect(startable(tester), isTrue);
  });

  /// «Enter — „Запустить“, когда она доступна.»
  testWidgets('Enter starts with the name trimmed', (tester) async {
    await open(tester, preselected: _c1);

    await tester.enterText(field, '  native-2  ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    final choice = await answered();
    expect((choice?.login, choice?.name), (_c1, 'native-2'));
  });

  testWidgets('Enter does nothing while «Start» is unavailable', (
    tester,
  ) async {
    await open(tester);

    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
  });

  /// «Esc — „Отмена“.»
  testWidgets('Esc and «Cancel» start nothing', (tester) async {
    await open(tester, preselected: _c1);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(await answered(), isNull);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await click(tester, find.byKey(const Key('new-session-cancel')));
    expect(await answered(), isNull);
  });

  group('the agent', () {
    Finder agent(AgentVendor vendor) =>
        find.byKey(Key('new-session-agent-${vendor.name}'));

    testWidgets('has no row when there is one to start', (tester) async {
      await open(tester, preselected: _c1);

      expect(agent(AgentVendor.claude), findsNothing);
      expect(agent(AgentVendor.codex), findsNothing);
    });

    /// Codex has one login, the owner's: the row of logins goes, and
    /// «Start» needs none.
    testWidgets('codex asks no login and starts with none', (tester) async {
      await open(tester, agents: const [AgentVendor.claude, AgentVendor.codex]);
      expect(login(_c1), findsOneWidget);
      expect(startable(tester), isFalse, reason: 'no login chosen');

      await click(tester, agent(AgentVendor.codex));

      expect(login(_c1), findsNothing);
      expect(startable(tester), isTrue);
      await click(tester, start);
      final choice = await answered();
      expect(
        (choice?.agent, choice?.login, choice?.name),
        (AgentVendor.codex, null, 'saqlume'),
      );
    });

    testWidgets('starts as chosen beforehand and turns back to Claude Code', (
      tester,
    ) async {
      await open(
        tester,
        preselected: _c2,
        agents: const [AgentVendor.claude, AgentVendor.codex],
        agent: AgentVendor.codex,
      );
      expect(login(_c2), findsNothing);

      await click(tester, agent(AgentVendor.claude));

      expect(login(_c2), findsOneWidget);
      await tester.enterText(field, 'other');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      final choice = await answered();
      expect(
        (choice?.agent, choice?.login, choice?.name),
        (AgentVendor.claude, _c2, 'other'),
      );
    });
  });
}
