import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/core/model/settings.dart';

import '../support/fake_helper.dart';
import '../support/fake_native_host.dart';
import '../support/snapshot_fixtures.dart';
import '../support/window_app.dart';

/// Which theme the dashboard opens in.
///
/// The panel has done this since it was written, and the window had neither
/// half of it: the frame followed the machine because its appearance was never
/// set, and the contents followed the machine because nothing stood in for the
/// setting until the first snapshot. The owner saw the theme he had chosen
/// arrive late, or not at all on a window opened before the helper answered.
void main() {
  testWidgets(
    'opens in the theme the owner was last in, until the helper says',
    (tester) async {
      final helper = FakeHelper();
      FakeNativeHost()
        ..reply('helperStatus', 'enabled')
        ..reply('mainAppLoginStatus', 'not_registered')
        ..reply('setMenuWords', null);
      await openWindow(tester, helper, initialTheme: AppTheme.dark);

      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.dark,
        reason: 'the window opened in the machine\'s theme, not in his',
      );

      helper.publish(snapshotJson(settings: settingsJson(theme: 'light')));
      await tester.pumpAndSettle();

      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.light,
        reason: 'the helper had spoken and was not heard',
      );
    },
  );

  /// A first launch, and a host too old to have been told: the machine's theme
  /// is the honest stand-in, not a guess at his.
  testWidgets('stands in the machine\'s theme when nothing was remembered', (
    tester,
  ) async {
    final helper = FakeHelper();
    FakeNativeHost()
      ..reply('helperStatus', 'enabled')
      ..reply('mainAppLoginStatus', 'not_registered')
      ..reply('setMenuWords', null);
    await openWindow(tester, helper);

    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.system,
    );
  });
}
