import 'dart:ui' show PointerDeviceKind;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/core/model/settings.dart' show defaultConsentArmDelay;
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/window/quit_plaque.dart';

void main() {
  const flutter = TerminalPlace(
    name: '~',
    programs: ['flutter', 'dart'],
    id: 't1',
    bottom: false,
  );

  group('QuitAsking', () {
    test('waits for the one answer, and a second question waits for it '
        'too', () async {
      final asking = QuitAsking();
      final first = asking.open(const QuitAsk(places: [flutter]));
      final second = asking.open(const QuitAsk(places: []));
      expect(asking.ask?.places, isEmpty, reason: 'the newer places show');

      asking
        ..answer(true)
        ..answer(false);
      expect(await first, isTrue);
      expect(await second, isTrue);
      expect(asking.ask, isNull);
    });

    test('takes new places while it waits, and keeps the unsent', () {
      final asking = QuitAsking()..update(const [flutter]);
      expect(asking.ask, isNull, reason: 'nothing waits, nothing shows');

      asking.open(const QuitAsk(places: [flutter], unsent: ['docs']));
      asking.update(const []);
      expect(asking.ask?.places, isEmpty);
      expect(asking.ask?.unsent, ['docs']);
      asking.answer(false);
    });
  });

  test('a place says its programs after its name', () {
    expect(flutter.label, '~ — flutter, dart');
  });

  /// No key of the owner's answers: he types into the console beside it.
  testWidgets('the plaque takes no keys and arms its answers late', (
    tester,
  ) async {
    final answers = <bool>[];
    final went = <QuitPlace>[];
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: QuitPlaque(
            ask: const QuitAsk(places: [flutter], unsent: ['docs']),
            onAnswer: answers.add,
            onGo: went.add,
          ),
        ),
      ),
    );
    final words = lookupAppLocalizations(const Locale('ru'));
    expect(find.text(words.quitPlaqueRunsOne), findsOneWidget);
    expect(find.text(words.quitUnsent('docs')), findsOneWidget);

    await tester.tap(find.text('~ — flutter, dart'));
    expect(went, [flutter], reason: 'going is never held back');
    await tester.tap(find.byKey(const Key('quit-plaque-quit')));
    expect(answers, isEmpty);
    expect(
      FocusManager.instance.primaryFocus?.context?.widget,
      isNot(isA<FilledButton>()),
    );

    await tester.pump(defaultConsentArmDelay);
    await tester.tap(find.byKey(const Key('quit-plaque-quit')));
    expect(answers, [true]);
  });

  /// A click on the plaque is not one beside the field that has the keys:
  /// on the desktop that takes them, and the window's quit left a picker's
  /// card with no field to give them back to, «курсор в консоли» (the
  /// owner, 2026-12-02).
  testWidgets('a click on the plaque leaves the keys where they are', (
    tester,
  ) async {
    final field = FocusNode();
    addTearDown(field.dispose);
    final answers = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Column(
            children: [
              QuitPlaque(
                ask: const QuitAsk(places: [flutter]),
                onAnswer: answers.add,
                onGo: (_) {},
              ),
              TextField(focusNode: field),
            ],
          ),
        ),
      ),
    );
    field.requestFocus();
    await tester.pump(defaultConsentArmDelay);
    expect(field.hasFocus, isTrue);

    await tester.tap(
      find.byKey(const Key('quit-plaque-quit')),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    expect(answers, [true]);
    expect(field.hasFocus, isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
