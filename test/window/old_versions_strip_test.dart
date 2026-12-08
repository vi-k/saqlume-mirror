import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/app/localized_app.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/window/agent_versions.dart';
import 'package:saqlume/window/old_versions_strip.dart';

void main() {
  const claude = FreeVersion(
    product: 'claude',
    version: '2.1.318',
    bytes: 312108 * 1024,
  );
  const codex = FreeVersion(
    product: 'codex-server',
    version: '0.166.0',
    bytes: 102400 * 1024,
  );

  Future<void> drawStrip(
    WidgetTester tester,
    List<FreeVersion> free, {
    Locale locale = const Locale('en'),
  }) => tester.pumpWidget(
    MaterialApp(
      theme: saqlumeDarkTheme,
      locale: locale,
      localizationsDelegates: localizationDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: SizedBox(
          width: 600,
          child: OldVersionsStrip(free: free, onPress: () {}),
        ),
      ),
    ),
  );

  /// The owner's word of 2026-11-09: the line said «Old Claude and Codex
  /// versions» while only Claude's were old.
  testWidgets('the heading names only whose old versions lie there', (
    tester,
  ) async {
    await drawStrip(tester, [claude]);
    expect(find.textContaining('Old Claude versions: '), findsOneWidget);
    expect(find.textContaining('Codex'), findsNothing);

    await drawStrip(tester, [codex]);
    expect(find.textContaining('Old Codex versions: '), findsOneWidget);
    expect(find.textContaining('Claude'), findsNothing);

    await drawStrip(tester, [claude, codex]);
    expect(
      find.textContaining('Old Claude and Codex versions: '),
      findsOneWidget,
    );
  });

  testWidgets('in Russian too', (tester) async {
    await drawStrip(tester, [claude], locale: const Locale('ru'));
    expect(
      find.textContaining('Старые версии Claude: можно освободить '),
      findsOneWidget,
    );
    expect(find.textContaining('Codex'), findsNothing);
  });
}
