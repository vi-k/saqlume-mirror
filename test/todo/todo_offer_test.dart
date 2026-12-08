import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/todo/todo_offer.dart';

Widget _host(Widget child) => MaterialApp(
  locale: const Locale('ru'),
  localizationsDelegates: localizationDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Material(child: child),
);

void main() {
  testWidgets('the offer lists what was found and always the three', (
    tester,
  ) async {
    final taken = <String>[];
    final pressed = <String>[];
    Widget offer(List<String> found, {String? notice}) => _host(
      TodoOffer(
        found: found,
        project: '/work/saqlume',
        onTake: taken.add,
        onChoose: () => pressed.add('choose'),
        onCreate: () => pressed.add('create'),
        onDecline: () => pressed.add('decline'),
        notice: notice,
      ),
    );

    await tester.pumpWidget(
      offer(['/work/saqlume/TODO.md', '/work/saqlume/docs/backlog.md']),
    );
    expect(find.text('Нашёлся TODO.md. Вести задачи в нём?'), findsOneWidget);
    expect(
      find.text('Нашёлся docs/backlog.md. Вести задачи в нём?'),
      findsOneWidget,
    );
    expect(find.text('Взять'), findsNWidgets(2));
    await tester.tap(find.text('Взять').last);
    expect(taken, ['/work/saqlume/docs/backlog.md']);
    await tester.tap(find.text('Выбрать файл…'));
    await tester.tap(find.text('Создать…'));
    await tester.tap(find.text('Закрыть'));
    expect(pressed, ['choose', 'create', 'decline']);

    await tester.pumpWidget(
      offer(const [], notice: 'Файл не найден: /work/saqlume/todo.md'),
    );
    expect(find.text('Файл не найден: /work/saqlume/todo.md'), findsOneWidget);
    expect(find.text('Взять'), findsNothing);
    expect(find.text('Выбрать файл…'), findsOneWidget);
    expect(find.text('Создать…'), findsOneWidget);
    expect(find.text('Закрыть'), findsOneWidget);
  });

  /// The owner's word of 2026-11-01: «когда файл не найден, сделай список
  /// доступных операций в колонку».
  testWidgets('the three stand one under another, at the same left', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        TodoOffer(
          found: const [],
          project: '/work/saqlume',
          onTake: (_) {},
          onChoose: () {},
          onCreate: () {},
          onDecline: () {},
          notice: 'Файл не найден: /work/saqlume/todo.md',
        ),
      ),
    );
    final buttons = [
      for (final words in ['Выбрать файл…', 'Создать…', 'Закрыть'])
        tester.getRect(
          find.ancestor(
            of: find.text(words),
            matching: find.byType(TextButton),
          ),
        ),
    ];
    for (var i = 1; i < buttons.length; i++) {
      expect(buttons[i].left, buttons[0].left);
      expect(buttons[i].top, greaterThanOrEqualTo(buttons[i - 1].bottom));
    }
  });
}
