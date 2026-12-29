import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/l10n/app_localizations.dart';

void main() {
  Future<BuildContext> openIn(
    WidgetTester tester,
    List<LocalizationsDelegate<Object?>> delegates,
  ) async {
    late BuildContext inside;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: delegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) {
            inside = context;
            return const SizedBox();
          },
        ),
      ),
    );
    return inside;
  }

  testWidgets('a Russian owner hears Material and Cupertino in Russian', (
    tester,
  ) async {
    final context = await openIn(tester, localizationDelegates);

    expect(MaterialLocalizations.of(context).copyButtonLabel, 'Копировать');
    expect(CupertinoLocalizations.of(context).copyButtonLabel, 'Копировать');
    expect(AppLocalizations.of(context)!.localeName, 'ru');
  });
}
