@Tags(['macos'])
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/console/console_palette.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/markdown/md_doc.dart';
import 'package:saqlume/markdown/md_grid_view.dart';

import '../support/golden_clock.dart';
import 'md_grid_helpers.dart';

/// The strip under a table scrolled sideways, as the owner took it on the
/// trial of task 445: from the table's left frame at its start, to its right
/// one at its end, in both themes.
void main() {
  goldensNeedUTC();

  // The frame's lines are the font's, and the test font draws a block for
  // each: the strip would have no frame to stand under.
  setUpAll(() async {
    final bytes = File('/System/Library/Fonts/Menlo.ttc').readAsBytesSync();
    await (FontLoader(
      consoleTextStyle.fontFamily,
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  });

  const text = '''
| Model | Maker | Context | Reasoning | Pictures | Notes |
|---|---|--:|---|---|---|
| first | Laboratory | 1000000 | adjustable | supported | a long text wraps in its column |
| second | University | 200000 | none | none | lib/markdown/md_pan.dart |
''';

  for (final brightness in Brightness.values) {
    testWidgets('the strip in the ${brightness.name} theme', (tester) async {
      tester.view
        ..physicalSize = const Size(840, 960)
        ..devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final links = ConsoleLinks(
        opener: const _Opener(),
        home: '/tmp',
        hostNames: const {},
        note: (_) {},
        beep: () {},
      );
      final grids = [for (var i = 0; i < 3; i++) GlobalKey()];
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: const Locale('en'),
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: ThemeData(brightness: brightness),
          home: Material(
            color: consoleTheme(brightness).background,
            child: Column(
              children: [
                for (final key in grids)
                  Expanded(
                    child: MdGridView(
                      key: key,
                      text: text,
                      look: MdLook.text,
                      links: links,
                      scrollbar: false,
                      frames: const [MdFrame(start: 0, mark: '●')],
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      for (final (index, key) in grids.indexed) {
        final render = mdGridUnder(tester, find.byKey(key));
        expect(render.mdLayout!.sideways(0), isTrue);
        final most = render.widthOf(0) - render.textWidth;
        render.sideways = {0: most * index / 2};
        // The table's bottom, where the strip is, is in the picture.
        expect(
          render.mdLayout!.lineCount * render.cellSize.height,
          lessThan(render.size.height),
        );
      }
      await tester.pump();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../goldens/md-strip-${brightness.name}.png'),
      );
    });
  }
}

class _Opener implements LinkOpener {
  const _Opener();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
