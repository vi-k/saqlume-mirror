import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/app/localized_app.dart' show saqlumeTheme;
import 'package:saqlume/core/model/load_desk.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/shared/dialogs/load_stop_dialog.dart';

/// The questions before the owner stops a run of the load desk, and before
/// he kills one that is stopping already (task 151, R12): whose, what, where
/// and how long, the way out in focus.
void main() {
  final now = DateTime.utc(2026, 8, 20, 0, 12);
  final holder = LoadHolder(
    token: 't1',
    place: 1,
    cwd: '/Users/me/development/my/saqlume',
    label: 'check.sh --fast',
    command: const ['scripts/check.sh', '--fast'],
    since: DateTime.utc(2026, 8, 19, 23, 58),
    heldSince: DateTime.utc(2026, 8, 20),
  );

  /// Opens the question on a press and keeps its answer.
  Future<List<bool>> open(
    WidgetTester tester, {
    required bool kill,
    String locale = 'ru',
    LoadRun? run,
    bool ofQueue = false,
  }) async {
    final answers = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: saqlumeTheme,
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: Locale(locale),
        home: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () async => answers.add(
                await askLoadStop(
                  context,
                  run: run ?? holder,
                  who: 'saqlume-149',
                  places: 2,
                  kill: kill,
                  now: now,
                  ofQueue: ofQueue,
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
    return answers;
  }

  String? focused(WidgetTester tester) {
    final focus = FocusManager.instance.primaryFocus?.context;
    if (focus == null) return null;
    final text = find.descendant(
      of: find.byWidget(focus.widget),
      matching: find.byType(Text),
    );
    return text.evaluate().isEmpty
        ? null
        : (tester.widget<Text>(text.first).data);
  }

  testWidgets('the stop asks whose run, what and how long, in Russian', (
    tester,
  ) async {
    await open(tester, kill: false);
    expect(find.text('Остановить прогон?'), findsOneWidget);
    expect(find.text('saqlume-149 · check.sh --fast'), findsOneWidget);
    expect(
      find.text('scripts/check.sh --fast · место 1 из 2 · идёт 12 мин'),
      findsOneWidget,
    );
    expect(find.text('Скажет обёртке, что прогон остановлен тобой.'), findsOne);
    expect(
      find.text('Пошлёт TERM команде прогона и всем её процессам.'),
      findsOne,
    );
    expect(find.text('Место освободится, когда обёртка выйдет.'), findsOne);
    expect(find.textContaining('Сессию это не останавливает'), findsOneWidget);
    expect(focused(tester), 'Отмена');
  });

  testWidgets('a run that stands has no place to free, and a periodic task '
      'stays on its schedule (task 152)', (tester) async {
    await open(
      tester,
      kill: false,
      run: LoadStanding(
        token: 't1',
        cwd: '/Users/me/development/my/saqlume',
        label: 'models',
        command: const ['scripts/models.sh'],
        since: DateTime.utc(2026, 8, 19, 23),
        stoodAt: DateTime.utc(2026, 8, 20),
        routine: const LoadRunRoutine(
          project: '/p',
          key: 'models-full',
          title: 'Models',
        ),
      ),
    );
    expect(find.text('scripts/models.sh · на паузе 12 мин'), findsOneWidget);
    expect(find.text('Место освободится, когда обёртка выйдет.'), findsNothing);
    expect(find.textContaining('Сессию это не останавливает'), findsNothing);
    expect(
      find.text(
        'Запуск сценария @models-full на этом кончится. Сам сценарий '
        'останется в расписании.',
      ),
      findsOneWidget,
    );
  });

  // TERM reaches the command under the wrapper alone: the script around it
  // goes on, and its run ends as that script ends (review of the pause of
  // task 152).
  testWidgets('a periodic run that is going is stopped at its step', (
    tester,
  ) async {
    await open(
      tester,
      kill: false,
      run: LoadHolder(
        token: 't1',
        place: 1,
        cwd: '/p',
        label: 'models',
        command: const ['scripts/models.sh'],
        since: DateTime.utc(2026, 8, 19, 23, 58),
        heldSince: DateTime.utc(2026, 8, 20),
        routine: const LoadRunRoutine(
          project: '/p',
          key: 'models-full',
          title: 'Models',
        ),
      ),
    );
    expect(find.textContaining('Остановится идущий шаг.'), findsOneWidget);
    expect(find.textContaining('на этом кончится'), findsNothing);
  });

  testWidgets('the stop says the same in English', (tester) async {
    await open(tester, kill: false, locale: 'en');
    expect(find.text('Stop the run?'), findsOneWidget);
    expect(
      find.text('scripts/check.sh --fast · place 1 of 2 · running 12 min'),
      findsOneWidget,
    );
    expect(focused(tester), 'Cancel');
  });

  testWidgets('Cancel answers no, the stop yes', (tester) async {
    var answers = await open(tester, kill: false);
    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    expect(answers, [false]);

    answers = await open(tester, kill: false);
    await tester.tap(find.widgetWithText(FilledButton, 'Остановить прогон'));
    await tester.pumpAndSettle();
    expect(answers, [true]);
  });

  testWidgets('Escape answers no', (tester) async {
    final answers = await open(tester, kill: false);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(answers, [false]);
  });

  testWidgets('the kill warns, its way on red, the way out in focus', (
    tester,
  ) async {
    final answers = await open(tester, kill: true);
    expect(find.text('Убить прогон?'), findsOneWidget);
    expect(find.text('saqlume-149 · check.sh --fast'), findsOneWidget);
    expect(find.textContaining('saqlume пошлёт KILL'), findsOneWidget);
    expect(find.textContaining('KILL нельзя перехватить'), findsOneWidget);
    expect(focused(tester), 'Оставить работать');
    final kill = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Убить'),
    );
    final context = tester.element(find.text('Убить'));
    expect(
      kill.style?.backgroundColor?.resolve({}),
      Theme.of(context).colorScheme.error,
    );

    await tester.tap(find.text('Оставить работать'));
    await tester.pumpAndSettle();
    expect(answers, [false]);
  });

  testWidgets('the kill in English, and its yes', (tester) async {
    final answers = await open(tester, kill: true, locale: 'en');
    expect(find.text('Kill the run?'), findsOneWidget);
    expect(find.text('Leave them running'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Kill'));
    await tester.pumpAndSettle();
    expect(answers, [true]);
  });

  group('a command of a project\'s queue (task 544)', () {
    testWidgets('is a command, not a run, and its terminal stays', (
      tester,
    ) async {
      await open(tester, kill: false, ofQueue: true);
      expect(find.text('Остановить команду?'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Остановить команду'), findsOne);
      expect(find.textContaining('Терминал останется'), findsOneWidget);
      expect(find.textContaining('прогон'), findsNothing);
    });

    testWidgets('of a session says that the session goes on', (tester) async {
      await open(
        tester,
        kill: false,
        ofQueue: true,
        run: LoadHolder(
          token: 't1',
          place: 1,
          sessionName: 'app-12',
          cwd: '/p/app',
          label: 'land',
          command: const ['scripts/land.sh'],
          since: DateTime.utc(2026, 8, 20),
          heldSince: DateTime.utc(2026, 8, 20),
        ),
      );
      expect(find.textContaining('Сессию это не останавливает'), findsOne);
      expect(find.textContaining('Терминал останется'), findsNothing);
    });

    testWidgets('is killed as a command', (tester) async {
      await open(tester, kill: true, ofQueue: true);
      expect(find.text('Убить команду?'), findsOneWidget);
      expect(find.textContaining('прогон'), findsNothing);
    });
  });
}
