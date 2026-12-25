// The fonts are read from macOS's own: a Linux runner has none.
@Tags(['macos'])
library;

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_font.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/console/console_palette.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/markdown/md_ansi.dart';
import 'package:saqlume/markdown/md_doc.dart' show MdLook;
import 'package:saqlume/markdown/md_grid_selection.dart';
import 'package:saqlume/markdown/md_grid_view.dart';

import 'md_grid_helpers.dart';

/// The console's first family, `monospace`, drawn by a Mac's own SF Mono,
/// its italic too: the test font's cells are whole pixels, and a run's
/// characters would land on the grid whatever it did. CJK from Arial
/// Unicode, a fallback of other advances and ascent. Courier New, a
/// family of the console's choice with Hebrew and Arabic letters a cell
/// wide.
const _fonts = {
  'monospace': [
    '/System/Library/Fonts/SFNSMono.ttf',
    '/System/Library/Fonts/SFNSMonoItalic.ttf',
  ],
  'Noto Sans Mono CJK SC': [
    '/System/Library/Fonts/Supplemental/Arial Unicode.ttf',
  ],
  'Courier New': ['/System/Library/Fonts/Supplemental/Courier New.ttf'],
};

final _here = _fonts.values.every(
  (files) => files.every((file) => File(file).existsSync()),
);

// Task 35, step c: a run of a line's cells is drawn in one paragraph, and
// its characters must stand where a paragraph a cell put them, pixel for
// pixel.
void main() {
  setUpAll(() async {
    if (!_here) return;
    for (final MapEntry(key: family, value: files) in _fonts.entries) {
      final loader = FontLoader(family);
      for (final file in files) {
        loader.addFont(
          Future.value(ByteData.sublistView(File(file).readAsBytesSync())),
        );
      }
      await loader.load();
    }
  });

  tearDown(() => debugMdGridRuns = true);

  final links = ConsoleLinks(
    opener: _Opener(),
    home: '/tmp',
    hostNames: const {},
    note: (_) {},
    beep: () {},
  );
  final boundary = GlobalKey();

  Future<RenderMdGrid> show(
    WidgetTester tester,
    String text, {
    MdLook look = MdLook.text,
    Uint16List? looks,
    String? language,
    double textScale = 1,
    Size size = const Size(420, 300),
    String? font,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MediaQuery(
          data: MediaQueryData(
            size: size,
            textScaler: TextScaler.linear(textScale),
          ),
          child: Material(
            child: ConsoleFont(
              style: consoleTextStyleFor(font),
              child: RepaintBoundary(
                key: boundary,
                child: MdGridView(
                  text: text,
                  look: look,
                  links: links,
                  plain: look == MdLook.source,
                  language: language,
                  looks: looks,
                  scrollbar: false,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return mdGridUnder(tester, find.byType(MdGridView));
  }

  int paragraphs(RenderMdGrid render) {
    var count = 0;
    expect(
      render,
      paints..everything((method, arguments) {
        if (method == #drawParagraph) count++;
        return true;
      }),
    );
    return count;
  }

  Future<Uint8List> pixels(WidgetTester tester, double ratio) async {
    final render =
        boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    return (await tester.runAsync(() async {
      final image = await render.toImage(pixelRatio: ratio);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      return bytes!.buffer.asUint8List();
    }))!;
  }

  /// Draws the grid both ways at [ratios] and expects the same pixels;
  /// the paragraphs drawn by runs and by cells.
  Future<({int runs, int cells})> same(
    WidgetTester tester,
    RenderMdGrid render, {
    List<double> ratios = const [1, 2],
  }) async {
    final result = <bool, int>{};
    final images = <bool, List<Uint8List>>{};
    for (final runs in [false, true]) {
      debugMdGridRuns = runs;
      render.markNeedsPaint();
      await tester.pump();
      result[runs] = paragraphs(render);
      images[runs] = [for (final r in ratios) await pixels(tester, r)];
    }
    for (var i = 0; i < ratios.length; i++) {
      final (cells, runs) = (images[false]![i], images[true]![i]);
      expect(runs.length, cells.length);
      expect(
        cells.toSet().length,
        greaterThan(2),
        reason: 'something drawn at ${ratios[i]}x',
      );
      var differ = 0, most = 0, firstAt = -1;
      for (var b = 0; b < cells.length; b++) {
        final d = (cells[b] - runs[b]).abs();
        if (d == 0) continue;
        if (firstAt < 0) firstAt = b ~/ 4;
        differ++;
        if (d > most) most = d;
      }
      expect(
        differ,
        0,
        reason:
            'at ${ratios[i]}x, $differ bytes differ, by up to $most, '
            'the first at pixel $firstAt',
      );
    }
    return (runs: result[true]!, cells: result[false]!);
  }

  group('a run draws what its cells do', () {
    testWidgets('prose, wrapped', (tester) async {
      final render = await show(
        tester,
        'The quick brown fox jumps over the lazy dog, 0123456789 '
                r'!"#$%&()*+,-./:;<=>?@[\]^_`{|}~ ' *
            4,
      );
      expect(render.cellSize.width % 1, isNot(0), reason: 'SF Mono\'s cell');
      final drawn = await same(tester, render);
      expect(drawn.runs * 5, lessThan(drawn.cells));
    });

    testWidgets('Cyrillic', (tester) async {
      final render = await show(
        tester,
        'Съешь же ещё этих мягких французских булок да выпей чаю. ' * 3,
      );
      final drawn = await same(tester, render);
      expect(drawn.runs * 5, lessThan(drawn.cells));
    });

    testWidgets('a log\'s colours, bold, italic, grounds', (tester) async {
      final read = mdAnsiRead(
        [
          for (var i = 0; i < 6; i++)
            '\x1b[3${i + 1}mINFO\x1b[0m 12:0$i:33 '
                '\x1b[1mserver\x1b[0m started on port 80$i '
                '\x1b[3;36mitalic note\x1b[0m '
                '\x1b[4${i + 1};30mground $i\x1b[0m '
                '\x1b[1;3;33mbold italic\x1b[0m done',
        ].join('\n'),
      )!;
      final render = await show(
        tester,
        read.text,
        look: MdLook.source,
        looks: read.looks,
      );
      final drawn = await same(tester, render);
      expect(drawn.runs * 3, lessThan(drawn.cells));
    });

    testWidgets('wide, emoji, combining marks and tabs among narrow '
        'characters', (tester) async {
      final render = await show(
        tester,
        'abc 漢字テスト def\n'
        'ghi 🙂 jkl 👍🏽 mno ⏺ pqr ★ stu\n'
        'v \u{1F469}\u{200D}\u{1F4BB} w \u{2764}\u{200D}\u{1F525} x\n'
        'café naïve x⃝ z\n'
        'a\tb\tc\tdone\n'
        'end ✓ ok',
        look: MdLook.source,
      );
      await same(tester, render);
    });

    testWidgets('a selection and a match found within a run', (tester) async {
      const text =
          'alpha beta gamma delta epsilon zeta eta theta iota kappa\n'
          'lambda mu nu xi omicron pi rho sigma tau upsilon';
      final render = await show(tester, text, look: MdLook.source);
      render
        ..selection = const MdSelection(9, 70)
        ..found = const [(start: 20, end: 27), (start: 80, end: 84)];
      await tester.pump();
      await same(tester, render);
    });

    testWidgets('a code line wider than the view, scrolled sideways', (
      tester,
    ) async {
      final line = [for (var i = 0; i < 40; i++) '"key$i": $i'].join(', ');
      final render = await show(
        tester,
        '{$line}\n{"short": true}',
        look: MdLook.source,
        language: 'json',
      );
      render.sideways = {0: 137.3};
      await tester.pump();
      expect(render.sidewaysOf(0), 137.3);
      final drawn = await same(tester, render);
      expect(drawn.runs * 3, lessThan(drawn.cells));
    });

    // The review of task 35, round 1: a paragraph put the letters right to
    // left, and a selection and a match took the columns of the text.
    testWidgets('Hebrew and Arabic among Latin letters', (tester) async {
      final render = await show(
        tester,
        'abc אבגד xyz\n'
        'one سلام two\n'
        'a1 ב2 c3 (שלום) end',
        look: MdLook.source,
        font: 'Courier New',
      );
      render.selection = const MdSelection(5, 7);
      await tester.pump();
      await same(tester, render);
    });

    testWidgets('text scaled', (tester) async {
      final render = await show(
        tester,
        'Scaled text of a log line, 2026-12-15 12:34:56 INFO ok. ' * 3,
        textScale: 1.15,
      );
      expect(render.cellSize.height, greaterThan(consoleTextStyle.fontSize));
      final drawn = await same(tester, render, ratios: const [1, 2, 3]);
      expect(drawn.runs * 5, lessThan(drawn.cells));
    });
  }, skip: _here ? false : 'no SF Mono, Arial Unicode or Courier New here');
}

final class _Opener implements LinkOpener {
  @override
  Future<bool> open(Uri target) async => true;

  @override
  Future<bool> select(String path) async => true;
}
