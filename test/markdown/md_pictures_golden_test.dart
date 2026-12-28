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
import 'package:saqlume/markdown/md_pictures.dart';
import 'package:saqlume/markdown/md_view.dart';
import 'package:saqlume/project/watched_file.dart';

import '../support/golden_clock.dart';
import '../support/real_io.dart';
import 'md_picture_files.dart';

/// Task 517: a markdown file's pictures on its page in both themes — badges
/// in a row with no captions, one wider than the page with its caption, one
/// in a list's item, one in a quote, and one that is not there.
void main() {
  goldensNeedUTC();

  // The bars of a quote are the font's, and the test font draws blocks.
  setUpAll(() async {
    final bytes = File('/System/Library/Fonts/Menlo.ttc').readAsBytesSync();
    await (FontLoader(
      consoleTextStyle.fontFamily,
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  });

  const badge =
      '<svg xmlns="http://www.w3.org/2000/svg" width="90" height="20">'
      '<rect width="90" height="20" rx="4" fill="#3a7"/>'
      '<circle cx="12" cy="10" r="5" fill="#fff"/></svg>';
  const text = '''
# Pictures

[![](ci.svg)](https://ci.dev/) ![](ci.svg)

The words before it.
![The whole window](wide.png)
The words after it.

- an item
- ![A picture of an item](small.png)

> Quoted words
> ![](small.png)

![Not there](missing.png)
''';

  for (final brightness in Brightness.values) {
    testWidgets('pictures in the ${brightness.name} theme', (tester) async {
      MdPictureBook.forget();
      final room = Directory.systemTemp.createTempSync('saqlume-md-golden');
      addTearDown(() => room.deleteSync(recursive: true));
      final dir = room.path;
      File('$dir/ci.svg').writeAsStringSync(badge);
      File('$dir/wide.png')
          .writeAsBytesSync(pngOf(1600, 240, colour: 0xC07030, dpi: 144));
      File('$dir/small.png').writeAsBytesSync(pngOf(120, 40));
      File('$dir/a.md').writeAsStringSync(text);
      final files = WatchedFiles();
      addTearDown(files.dispose);
      final document = files.hold('$dir/a.md');
      tester.view
        ..physicalSize = const Size(840, 1120)
        ..devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: const Locale('en'),
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: ThemeData(brightness: brightness),
          home: Material(
            color: consoleTheme(brightness).background,
            child: MarkdownView(
              path: '$dir/a.md',
              document: document,
              links: ConsoleLinks(
                opener: const _Opener(),
                home: dir,
                hostNames: const {},
                note: (_) {},
                beep: () {},
              ),
            ),
          ),
        ),
      );
      // Each picture decoded: three PNG, their images drawn.
      await settleIo(tester, () {
        final images = find.byType(RawImage).evaluate();
        return images.length == 3 &&
            images.every((image) => (image.widget as RawImage).image != null);
      });
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../goldens/md-pictures-${brightness.name}.png'),
      );
    });
  }
}

class _Opener implements LinkOpener {
  const _Opener();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
