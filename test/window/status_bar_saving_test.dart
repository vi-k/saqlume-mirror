import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/action_log.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/blocks/agent_marks.dart';
import 'package:saqlume/tracker/tracker_push.dart';
import 'package:saqlume/tracker/tracker_saving.dart';
import 'package:saqlume/tracker/tracker_saving_note.dart';
import 'package:saqlume/window/status_bar.dart' show statusBarQuiet;
import 'package:saqlume/window/status_bar_saving.dart';

import '../support/action_log_heard.dart';

/// Six in the evening on the case's clock: `TZ=UTC`.
final now = DateTime.utc(2026, 12, 15, 18);

void main() {
  setUpAll(initializeDateFormatting);

  late int presses;

  Future<void> pump(
    WidgetTester tester,
    TrackerSavingView view, {
    Locale locale = const Locale('ru'),
  }) async {
    presses = 0;
    await withClock(Clock.fixed(now), () async {
      await tester.pumpWidget(
        MaterialApp(
          theme: saqlumeDarkTheme,
          locale: locale,
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Center(
              child: StatusBarSaving(view: view, onPress: () => presses++),
            ),
          ),
        ),
      );
    });
  }

  final item = find.byKey(const ValueKey('status-bar-tracker-saving'));
  Color colourOf(WidgetTester tester, String text) =>
      tester.widget<Text>(find.text(text)).style!.color!;
  AgentSign? signOf(WidgetTester tester) {
    final marks = find.descendant(of: item, matching: find.byType(AgentMark));
    return marks.evaluate().isEmpty
        ? null
        : tester.widget<AgentMark>(marks).sign;
  }

  BuildContext context(WidgetTester tester) => tester.element(item);

  testWidgets('saved: a tick and the time, quiet', (tester) async {
    await pump(
      tester,
      TrackerSavingView(
        shape: TrackerSavedShape.saved,
        savedAt: DateTime.utc(2026, 12, 15, 17, 34),
      ),
    );
    expect(find.text('17:34'), findsOneWidget);
    expect(signOf(tester), AgentSign.tick);
    expect(
      colourOf(tester, '17:34'),
      statusBarQuiet(Theme.of(context(tester))),
    );
  });

  testWidgets('something new: the tray and the time, quiet; amber after a '
      'day', (tester) async {
    await pump(
      tester,
      TrackerSavingView(
        shape: TrackerSavedShape.fresh,
        savedAt: DateTime.utc(2026, 12, 15, 9, 5),
      ),
    );
    expect(find.text('09:05'), findsOneWidget);
    expect(signOf(tester), AgentSign.upload);
    expect(
      colourOf(tester, '09:05'),
      statusBarQuiet(Theme.of(context(tester))),
    );
    await pump(
      tester,
      TrackerSavingView(
        shape: TrackerSavedShape.stale,
        savedAt: DateTime.utc(2026, 12, 12, 9, 5),
      ),
    );
    // Not saved today: the date in place of the time.
    expect(find.text('12 дек.'), findsOneWidget);
    expect(colourOf(tester, '12 дек.'), trackerSavingAmber(saqlumeDarkTheme));
  });

  testWidgets('never saved: amber words', (tester) async {
    await pump(tester, const TrackerSavingView(shape: TrackerSavedShape.never));
    expect(find.text('не сохраняли'), findsOneWidget);
    expect(
      colourOf(tester, 'не сохраняли'),
      trackerSavingAmber(saqlumeDarkTheme),
    );
    await pump(
      tester,
      const TrackerSavingView(shape: TrackerSavedShape.never),
      locale: const Locale('en'),
    );
    expect(find.text('not saved yet'), findsOneWidget);
  });

  testWidgets('a save under way: a ring and the percent, no press', (
    tester,
  ) async {
    await pump(
      tester,
      const TrackerSavingView(shape: TrackerSavedShape.fresh, percent: 45),
    );
    expect(find.text('45%'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('status-bar-tracker-saving-ring')),
      findsOneWidget,
    );
    await tester.tap(item);
    expect(presses, 0);
  });

  testWidgets('a press saves, and the journal of actions says so', (
    tester,
  ) async {
    final said = actionsHeard();
    await pump(tester, const TrackerSavingView(shape: TrackerSavedShape.never));
    await tester.tap(item);
    expect(presses, 1);
    await tester.runAsync(actionLog.flush);
    expect(
      [
        for (final line in said)
          {
            for (final e in line.entries)
              if (e.key != 'timestamp') e.key: e.value,
          },
      ],
      [
        {
          'event': 'tracker_press',
          'place': 'status_bar',
          'what': 'save_tracker',
        },
      ],
    );
  });

  testWidgets('a failure: red and short; foreign changes red too', (
    tester,
  ) async {
    const short = {
      TrackerPushFailure.rejected: 'чужие перемены',
      TrackerPushFailure.refused: 'сервер отказал',
      TrackerPushFailure.offline: 'нет связи',
      TrackerPushFailure.login: 'нет входа',
      TrackerPushFailure.missing: 'нет доступа',
      TrackerPushFailure.silent: 'нет ответа',
      TrackerPushFailure.other: 'не сохранено',
    };
    for (final MapEntry(key: failure, value: text) in short.entries) {
      await pump(
        tester,
        TrackerSavingView(
          shape: TrackerSavedShape.saved,
          savedAt: now,
          failure: TrackerPushOutcome.failed(failure, 'git said'),
        ),
      );
      expect(find.text(text), findsOneWidget, reason: failure.name);
      expect(colourOf(tester, text), saqlumeDarkTheme.colorScheme.error);
    }
    await pump(
      tester,
      const TrackerSavingView(shape: TrackerSavedShape.foreign),
    );
    expect(
      colourOf(tester, 'чужие перемены'),
      saqlumeDarkTheme.colorScheme.error,
    );
  });

  testWidgets("the card says the whole sentence and git's words", (
    tester,
  ) async {
    await pump(
      tester,
      TrackerSavingView(
        shape: TrackerSavedShape.saved,
        savedAt: now,
        failure: const TrackerPushOutcome.failed(
          TrackerPushFailure.login,
          "fatal: could not read Username for 'https://github.com'",
        ),
      ),
    );
    final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await pointer.addPointer(location: Offset.zero);
    addTearDown(pointer.removePointer);
    await pointer.moveTo(tester.getCenter(item));
    await tester.pump(const Duration(milliseconds: 300));
    final card = find.byKey(const ValueKey('status-bar-tracker-saving-card'));
    expect(card, findsOneWidget);
    for (final line in [
      'Git не смог войти на сервер',
      "fatal: could not read Username for 'https://github.com'",
      'Нажми, чтобы сохранить',
    ]) {
      expect(
        find.descendant(of: card, matching: find.text(line)),
        findsOneWidget,
        reason: line,
      );
    }
  });
}
