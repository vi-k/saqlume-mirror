import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/shared/dialogs/session_held_lines.dart';
import 'package:saqlume/tracker/tracker_holding.dart';

/// What a question that takes a session away says of what it holds, in the
/// words of both languages (task 193).
void main() {
  Future<void> show(
    WidgetTester tester,
    List<TrackerHeldItem> items, {
    required bool letGo,
    String locale = 'ru',
  }) => tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: localizationDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: Locale(locale),
      home: Material(
        child: SessionHeldLines(
          held: SessionHeld(ChangeNotifier(), () => items),
          letGo: letGo,
        ),
      ),
    ),
  );

  TrackerHeldItem item(
    TrackerHeldKind kind,
    int number, {
    String? title = 'Слово',
    String? stage,
  }) => (project: '/p', kind: kind, number: number, title: title, stage: stage);

  testWidgets('one task is one sentence, said as the object of it', (
    tester,
  ) async {
    await show(tester, [
      item(TrackerHeldKind.task, 170, stage: 'Проектирование'),
    ], letGo: true);

    expect(
      find.text('Сессия держит задачу 170 «Слово» на этапе «Проектирование».'),
      findsOneWidget,
    );
    expect(
      find.text('Задача будет отпущена: её сможет взять другая сессия.'),
      findsOneWidget,
    );
  });

  testWidgets('a release with no name goes by its number, and stays', (
    tester,
  ) async {
    await show(tester, [
      item(TrackerHeldKind.release, 9, title: null),
    ], letGo: false);

    expect(find.text('Сессия держит выпуск 9.'), findsOneWidget);
    expect(
      find.text(
        'Выпуск останется за сессией: вернёшь беседу — сессия продолжит его.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('more are a heading and a line each', (tester) async {
    await show(tester, [
      item(TrackerHeldKind.epic, 186),
      item(TrackerHeldKind.task, 170, stage: 'Проба'),
    ], letGo: true);

    expect(find.text('Сессия держит:'), findsOneWidget);
    expect(find.text('эпик 186 «Слово»'), findsOneWidget);
    expect(find.text('задача 170 «Слово», этап «Проба»'), findsOneWidget);
    expect(
      find.text('Они будут отпущены: их сможет взять другая сессия.'),
      findsOneWidget,
    );
  });

  testWidgets('nothing held says nothing', (tester) async {
    await show(tester, const [], letGo: true);

    expect(find.byKey(const ValueKey('session-held-lines')), findsNothing);
  });
}
