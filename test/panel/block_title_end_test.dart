import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/app/localized_app.dart' show saqlumeTheme;
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/panel/compact_block.dart';

/// The words after a block's name may say more under the pointer: the runs
/// block's count of places hints the share of the machine a place gives
/// (task 151, R2).
void main() {
  Future<void> pump(WidgetTester tester, Widget block) => tester.pumpWidget(
    MaterialApp(
      theme: saqlumeTheme,
      localizationsDelegates: localizationDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: SizedBox(width: 300, child: block)),
    ),
  );

  Future<void> hover(WidgetTester tester, Finder target) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(target));
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('the count of a block of rows hints what it means', (
    tester,
  ) async {
    await pump(
      tester,
      CompactBlock(
        title: 'Runs',
        titleEnd: '1 of 2',
        titleEndHint: 'Places: 2. Each: cores 7, memory 16 GB.',
        empty: '',
        rows: const [],
      ),
    );
    await hover(tester, find.text('1 of 2'));
    expect(
      find.text('Places: 2. Each: cores 7, memory 16 GB.'),
      findsOneWidget,
    );
  });

  testWidgets('the count of a block with a body of its own hints too', (
    tester,
  ) async {
    await pump(
      tester,
      const CompactBlock.body(
        title: 'Runs',
        titleEnd: 'free: 2 of 2',
        titleEndHint: 'Places: 2.',
        body: SizedBox.shrink(),
      ),
    );
    await hover(tester, find.text('free: 2 of 2'));
    expect(find.text('Places: 2.'), findsOneWidget);
  });

  testWidgets('a count with no hint stands as it was', (tester) async {
    await pump(
      tester,
      CompactBlock(
        title: 'Tracker',
        titleEnd: '· hidden 3',
        empty: '',
        rows: const [],
      ),
    );
    expect(
      find.ancestor(
        of: find.text('· hidden 3'),
        matching: find.byType(Tooltip),
      ),
      findsNothing,
    );
  });
}
