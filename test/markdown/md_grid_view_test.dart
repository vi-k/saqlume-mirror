import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/console/project_files.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/markdown/md_ansi.dart';
import 'package:saqlume/markdown/md_copy.dart';
import 'package:saqlume/markdown/md_diff.dart';
import 'package:saqlume/markdown/md_doc.dart';
import 'package:saqlume/markdown/md_glyphs.dart' show MdGlyphs;
import 'package:saqlume/markdown/md_grid_selection.dart';
import 'package:saqlume/markdown/md_grid_view.dart';
import 'package:saqlume/markdown/md_inline.dart' show MdInk, MdRange;
import 'package:saqlume/markdown/md_layout.dart' show MdTableEdge;
import 'package:saqlume/window/edit_menu.dart';

import 'md_grid_helpers.dart';

void main() {
  /// Task 406: a link's place after the file's name is the address's, and
  /// a section names a heading.
  group('a link to a place in a file', () {
    test("the place is kept as written, not read as folders", () {
      expect(mdLinkPath('b.html#x', folder: '/p/docs'), '/p/docs/b.html#x');
      expect(
        mdLinkPath('../b.html?u=https://x/y#z', folder: '/p/docs'),
        '/p/b.html?u=https://x/y#z',
      );
      expect(
        mdLinkPath('b.html?p=a/../c', folder: '/p/docs'),
        '/p/docs/b.html?p=a/../c',
      );
      expect(mdLinkPath('./notes.md', folder: '/p/docs'), '/p/docs/notes.md');
    });

    // The review of task 406, round 1, finding 3: the stops and commas at
    // a place's end are the link's, not a sentence's, and a console reads
    // a path's end as a sentence's. Encoded they are the same address.
    test("the stops and commas at a place's end stay its own", () {
      final dots = mdLinkPath('b.html?d=..', folder: '/p/docs');
      expect(dots, '/p/docs/b.html?d=%2E%2E');
      expect(consoleLinkPlace(dots, '/p/docs/b.html'), '?d=%2E%2E');
      expect(Uri.parse(dots).queryParameters['d'], '..');
      final section = mdLinkPath('/p/notes.md#hello...,', folder: '/p/docs');
      expect(section, '/p/notes.md#hello%2E%2E%2E%2C');
      expect(consoleLinkPlace(section, '/p/notes.md'), '#hello%2E%2E%2E%2C');
      expect(mdLinkPath('b.html#a.b', folder: '/p'), '/p/b.html#a.b');
      expect(mdLinkPath('../notes.md.', folder: '/p/docs'), '/p/notes.md.');
    });

    test('a section names the first heading of its words', () {
      final doc = MdDoc.parse(
        '# Начало\n\ntext\n\n## Ошибки и сбои\n\nmore\n\n## Ошибки и сбои\n',
      );
      expect(mdHeadingNode(doc, 'начало'), isNotNull);
      final errors = mdHeadingNode(doc, 'ошибки-и-сбои');
      expect(errors, isNotNull);
      expect(doc.nodes[errors!].firstLine, 4);
      expect(
        mdHeadingNode(doc, Uri.encodeComponent('Ошибки-и-сбои')),
        errors,
        reason: 'an address writes it encoded, in any case',
      );
      expect(mdHeadingNode(doc, 'нет'), isNull);
      expect(mdHeadingNode(doc, '%E0%A4'), isNull, reason: 'no UTF-8');
    });
  });

  final links = ConsoleLinks(
    opener: _Opener(),
    home: '/tmp',
    hostNames: const {},
    note: (_) {},
    beep: () {},
  );
  final grid = find.byType(MdGridView);
  String? copied;

  Future<void> show(
    WidgetTester tester,
    String text, {
    Size size = const Size(600, 400),
    double? maxHeight,
    MdLook look = MdLook.text,
    int endLines = 0,
    int endRoom = 0,
    bool scrollbar = true,
    List<MdFrame> frames = const [],
    bool followEnd = false,
    int? place,
    ValueChanged<int>? onPlace,
    ValueChanged<bool>? onEnd,
    ValueChanged<bool>? onRoomEnd,
    bool endHolds = false,
    String? language,
    bool plain = false,
    MdDiff? diff,
    Uint16List? looks,
    Duration? after,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final view = MdGridView(
      text: text,
      look: look,
      links: links,
      maxHeight: maxHeight,
      endLines: endLines,
      endRoom: endRoom,
      scrollbar: scrollbar,
      frames: frames,
      followEnd: followEnd,
      place: place,
      onPlace: onPlace,
      onEnd: onEnd,
      onRoomEnd: onRoomEnd,
      endHolds: endHolds,
      plain: plain || language != null,
      language: language,
      diff: diff,
      looks: looks,
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: maxHeight == null
              ? view
              : Align(alignment: Alignment.topLeft, child: view),
        ),
      ),
      duration: after,
    );
    await tester.pump();
  }

  // Task 513: the label was made as the grid was laid out and never again,
  // so VoiceOver read the text that had long scrolled away.
  testWidgets('its label follows what is in sight as it scrolls', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await show(tester, [for (var n = 0; n < 200; n++) 'row $n'].join('\n\n'));
    String label() => mdGridUnder(tester, grid).debugSemantics!.label;
    expect(label(), contains('row 0\n'));
    tester
        .state<ScrollableState>(
          find.descendant(of: grid, matching: find.byType(Scrollable)).first,
        )
        .position
        .jumpTo(2000);
    await tester.pump();
    final drawn = mdGridDrawn(tester, grid).join('\n');
    expect(drawn, isNot(contains('row 0\n')));
    expect(label(), drawn);
    semantics.dispose();
  });

  testWidgets('with no one to read it, a scroll makes no label', (
    tester,
  ) async {
    await show(tester, [for (var n = 0; n < 200; n++) 'row $n'].join('\n\n'));
    tester
        .state<ScrollableState>(
          find.descendant(of: grid, matching: find.byType(Scrollable)).first,
        )
        .position
        .jumpTo(2000);
    await tester.pump();
    expect(mdGridDrawn(tester, grid), isNot(contains('row 0')));
    expect(mdGridUnder(tester, grid).debugSemantics, isNull);
  }, semanticsEnabled: false);

  /// What the cases copy, caught from the platform channel.
  String? catchCopies(WidgetTester tester) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    return copied = null;
  }

  /// The point of [line], [column] of the grid, in the middle of its cell.
  Offset at(WidgetTester tester, int line, double column) {
    final cell = mdGridUnder(tester, grid).cellSize;
    return tester.getTopLeft(grid) +
        Offset(
          RenderMdGrid.inset + column * cell.width,
          (line + 0.5) * cell.height,
        );
  }

  Future<void> chord(
    WidgetTester tester,
    LogicalKeyboardKey key, {
    bool alt = false,
  }) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    if (alt) await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(key);
    if (alt) await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();
  }

  String paragraphs(int count, String word) =>
      [for (var i = 0; i < count; i++) '$word $i'].join('\n\n');

  testWidgets('draws the lines in view only', (tester) async {
    await show(tester, paragraphs(2000, 'абзац'));
    final drawn = mdGridDrawn(tester, grid);
    expect(drawn.length, lessThan(40));
    expect(drawn.first, 'абзац 0');
  });

  testWidgets('scrolls and the drawn lines follow', (tester) async {
    await show(tester, paragraphs(2000, 'абзац'));
    await tester.drag(grid, const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(mdGridDrawn(tester, grid).first, isNot('абзац 0'));
  });

  testWidgets('keys scroll after a press', (tester) async {
    await show(tester, paragraphs(200, 'line'), size: const Size(600, 200));
    final position = tester
        .state<ScrollableState>(
          find.descendant(of: grid, matching: find.byType(Scrollable)),
        )
        .position;
    await tester.tap(grid);
    await tester.pump();
    Future<double> press(LogicalKeyboardKey key, {bool meta = false}) async {
      if (meta) await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(key);
      if (meta) await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      return position.pixels;
    }

    final line = await press(LogicalKeyboardKey.arrowDown);
    expect(line, greaterThan(0));
    expect(line, lessThan(100));
    expect(await press(LogicalKeyboardKey.arrowUp), 0);
    final page = await press(LogicalKeyboardKey.pageDown);
    expect(page, greaterThan(100));
    expect(await press(LogicalKeyboardKey.space), greaterThan(page));
    expect(await press(LogicalKeyboardKey.end), position.maxScrollExtent);
    expect(await press(LogicalKeyboardKey.home), 0);
    expect(
      await press(LogicalKeyboardKey.arrowDown, meta: true),
      position.maxScrollExtent,
    );
    expect(await press(LogicalKeyboardKey.arrowUp, meta: true), 0);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  // The review of task 225: the words' right edge was taken one cell after
  // the last's column where no character follows it on the line, half of
  // a wide one left out.
  testWidgets('words ending in a wide character at the end of their line '
      'take both its cells', (tester) async {
    const text = 'hay 漢';
    await show(tester, text);
    final render = mdGridUnder(tester, grid);
    final at = text.indexOf('漢');
    final place = render.mdLayout!.placeOf(at)!;
    final line = render.mdLayout!.line(place.line);
    expect(place.unit, line.text.length - 1, reason: 'last on its line');
    final cell = render.cellSize;
    final across = tester
        .state<MdGridViewState>(grid)
        .wordsAcross(
          render.localToGlobal(Offset(0, (place.line + 0.5) * cell.height)),
          at,
          at + 1,
        )!;
    final left = render.localToGlobal(Offset(render.left, 0)).dx;
    final column = line.columns[place.unit];
    expect(across.left, left + column * cell.width);
    expect(across.right, left + (column + 2) * cell.width);
  });

  testWidgets('a wide table scrolls sideways alone', (tester) async {
    final header = [for (var i = 0; i < 30; i++) 'c$i'];
    await show(
      tester,
      'para\n\n| ${header.join(' | ')} |\n'
      '|${List.filled(30, '---').join('|')}|',
    );
    final render = mdGridUnder(tester, grid);
    expect(render.mdLayout!.sideways(1), isTrue);
    final cell = render.cellSize;
    final table = tester.getTopLeft(grid) + Offset(40, cell.height * 3.5);
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(pointer.hover(table));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 60)));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(render.sidewaysOf(1), 60);
    expect(render.sidewaysOf(0), 0);
    final vertical = tester
        .state<ScrollableState>(
          find.descendant(of: grid, matching: find.byType(Scrollable)),
        )
        .position;
    expect(vertical.pixels, 0);
    await tester.sendEventToBinding(pointer.scroll(const Offset(-100, 0)));
    await tester.pump();
    expect(render.sidewaysOf(1), 0);
    final over = tester.getTopLeft(grid) + Offset(40, cell.height * 0.5);
    await tester.sendEventToBinding(pointer.hover(over));
    await tester.sendEventToBinding(pointer.scroll(const Offset(50, 0)));
    await tester.pump();
    expect(render.sidewaysOf(0), 0);
  });

  // The owner's words of 2026-12-27: «сейчас в Беседе при копировании
  // цитаты выделяется только текст, но копируется вместе с |»; a selection
  // that starts on the bar takes the bars, one from the words does not.
  testWidgets("a quote is painted and copied with its bars from a press on "
      'one, without them from a press on its words', (tester) async {
    catchCopies(tester);
    await show(
      tester,
      '> one\n\n> two\n\n> three',
      frames: const [MdFrame(start: 0, mark: '⏺')],
    );
    final render = mdGridUnder(tester, grid);
    expect(render.drawn, ['⏺ │ one', '', '  │ two', '', '  │ three']);

    /// The first cell painted on each line.
    Map<int, int> lit() {
      final cell = render.cellSize;
      final painted = <int, int>{};
      expect(
        render,
        paints..everything((method, arguments) {
          if (method != #drawRect) return true;
          final rect = arguments.first! as Rect;
          final line = (rect.top / cell.height).round();
          final from = ((rect.left - render.left) / cell.width).round();
          painted.update(
            line,
            (was) => from < was ? from : was,
            ifAbsent: () => from,
          );
          return true;
        }),
      );
      return painted;
    }

    /// The middle of the cell [column] of [line]: a frame's page has no
    /// inset.
    Offset cellAt(int line, double column) =>
        tester.getTopLeft(grid) +
        Offset(
          render.left + column * render.cellSize.width,
          (line + 0.5) * render.cellSize.height,
        );

    Future<void> drag((int, double) from, (int, double) to) async {
      final gesture = await tester.startGesture(
        cellAt(from.$1, from.$2),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveTo(cellAt(to.$1, to.$2));
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 500));
      await chord(tester, LogicalKeyboardKey.keyC);
    }

    const bar = 2.5, word = 4.1, end = 20.0;
    await drag((0, word), (4, end));
    expect(copied, 'one\n\ntwo\n\nthree');
    expect(lit(), {0: 4, 2: 4, 4: 4});

    await drag((0, bar), (4, end));
    expect(copied, '│ one\n\n│ two\n\n│ three');
    expect(lit(), {0: 2, 2: 2, 4: 2});

    // Drawn upwards, by the end that comes first.
    await drag((4, end), (2, bar));
    expect(copied, '│ two\n\n│ three');
    expect(lit(), {2: 2, 4: 2});
    await drag((4, end), (2, word));
    expect(copied, 'two\n\nthree');
    expect(lit(), {2: 4, 4: 4});

    // Shift and a press go on from the press before, and with its bars.
    await drag((0, bar), (0, end));
    expect(copied, '│ one');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tapAt(cellAt(2, end), kind: PointerDeviceKind.mouse);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump(const Duration(milliseconds: 500));
    await chord(tester, LogicalKeyboardKey.keyC);
    expect(copied, '│ one\n\n│ two');

    // From a press that selected nothing as well (the review of task 580).
    for (final (column, said) in [
      (bar, '│ one\n\n│ two'),
      (word, 'one\n\ntwo'),
    ]) {
      await tester.tapAt(cellAt(0, column), kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 500));
      expect(render.selection, isNull);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.tapAt(cellAt(2, end), kind: PointerDeviceKind.mouse);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump(const Duration(milliseconds: 500));
      await chord(tester, LogicalKeyboardKey.keyC);
      expect(copied, said);
    }

    // Escape lets the selection go and the press it began with.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tapAt(cellAt(2, end), kind: PointerDeviceKind.mouse);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump(const Duration(milliseconds: 500));
    expect(render.selection, isNull);

    // Three presses take the node, with its bars from one on them.
    for (final (column, said) in [(bar, '│ two'), (word, 'two')]) {
      for (var click = 0; click < 3; click++) {
        await tester.tapAt(cellAt(2, column), kind: PointerDeviceKind.mouse);
      }
      await tester.pump(const Duration(milliseconds: 500));
      await chord(tester, LogicalKeyboardKey.keyC);
      expect(copied, said);
    }

    // From the message's mark, with it and the indent under it (task 582).
    await drag((0, 0.5), (4, end));
    expect(copied, '⏺ │ one\n\n  │ two\n\n  │ three');
    expect(lit(), {0: 0, 2: 0, 4: 0});

    // All of it has no press to start from: it is whole.
    await drag((0, word), (0, end));
    await chord(tester, LogicalKeyboardKey.keyA);
    await chord(tester, LogicalKeyboardKey.keyC);
    expect(copied, '⏺ │ one\n\n  │ two\n\n  │ three');
    expect(lit(), {0: 0, 2: 0, 4: 0});
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('code is selected and copied without its common indent', (
    tester,
  ) async {
    /// The cells painted on each line, as the grounds cover them.
    Map<int, Set<int>> lit() {
      final render = mdGridUnder(tester, grid);
      final cell = render.cellSize;
      final painted = <int, Set<int>>{};
      expect(
        render,
        paints..everything((method, arguments) {
          if (method != #drawRect) return true;
          final rect = arguments.first! as Rect;
          final line = (rect.top / cell.height).round();
          final from = ((rect.left - render.left) / cell.width).round();
          final to = ((rect.right - render.left) / cell.width).round();
          painted.putIfAbsent(line, () => {}).addAll([
            for (var x = from; x < to; x++) x,
          ]);
          return true;
        }),
      );
      return painted;
    }

    Set<int> cells(int from, int to) => {for (var x = from; x < to; x++) x};

    late MdSelection chosen;
    Future<void> select(int from, int to) async {
      chosen = MdSelection(from, to);
      tester.state<MdGridViewState>(grid).debugSelect(chosen);
      await tester.pump();
    }

    String copy() => mdCopyShown(mdGridUnder(tester, grid).mdLayout!, chosen);

    const code = 'class A {\n  void f() {\n    b();\n\n  }\n}';
    await show(tester, code, look: MdLook.source, language: 'dart');
    // From the start of the `void` line to the end of its `}`: two spaces
    // in common, the two more of `b();` kept, the empty line as it is.
    await select(code.indexOf('  void'), code.lastIndexOf('}'));
    expect(lit(), {1: cells(2, 12), 2: cells(2, 8), 4: cells(2, 3)});
    expect(copy(), 'void f() {\n  b();\n\n}');

    // From inside a line's text: its indent is not the selection's, the
    // lines after it give the common one.
    await select(code.indexOf('id f'), code.lastIndexOf('}'));
    expect(lit(), {1: cells(4, 12), 2: cells(2, 8), 4: cells(2, 3)});
    expect(copy(), 'id f() {\n  b();\n\n}');

    // From the text of a line deeper than those after it: its own indent
    // past the common one goes with it.
    await select(code.indexOf('b();'), code.lastIndexOf('}') - 1);
    expect(lit(), {2: cells(2, 8), 4: cells(2, 3)});
    expect(copy(), '  b();\n\n}');
    // From inside its indent the same; from after its first character,
    // only what is selected.
    await select(code.indexOf('b();') - 1, code.lastIndexOf('}') - 1);
    expect(copy(), '  b();\n\n}');
    await select(code.indexOf('();'), code.lastIndexOf('}') - 1);
    expect(lit(), {2: cells(5, 8), 4: cells(2, 3)});
    expect(copy(), '();\n\n}');

    // A line at the edge has none in common.
    await select(0, code.length);
    expect(copy(), code);

    // A code block's lines as well, in either look.
    const page = '```\n    x = 1;\n      y = 2;\n```';
    for (final look in MdLook.values) {
      await show(tester, page, look: look);
      await select(page.indexOf('    x'), page.indexOf(';\n```') + 1);
      expect(copy(), 'x = 1;\n  y = 2;', reason: '$look');
      final layout = mdGridUnder(tester, grid).mdLayout!;
      final line = [
        for (var i = 0; i < layout.lineCount; i++) layout.line(i).text,
      ].indexWhere((text) => text.contains('x = 1;'));
      final x = layout.line(line).text.indexOf('x');
      expect(lit()[line], cells(x, x + 6), reason: '$look');
      expect(lit()[line + 1], cells(x, x + 8), reason: '$look');
    }
  });

  testWidgets('a node no longer sideways is drawn from its start', (
    tester,
  ) async {
    final header = [for (var i = 0; i < 30; i++) 'c$i'];
    final text =
        'para\n\n| ${header.join(' | ')} |\n'
        '|${List.filled(30, '---').join('|')}|';
    await show(tester, text);
    final render = mdGridUnder(tester, grid);
    final cell = render.cellSize;
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(
      pointer.hover(tester.getTopLeft(grid) + Offset(40, cell.height * 3.5)),
    );
    await tester.sendEventToBinding(pointer.scroll(const Offset(60, 0)));
    await tester.pump();
    expect(render.sidewaysOf(1), 60);
    // Wide enough for the whole table: it stands from its left frame.
    await show(tester, text, size: const Size(6000, 400));
    expect(render.mdLayout!.sideways(1), isFalse);
    expect(render.sidewaysOf(1), 0);
    // Back to narrow: the table may scroll again, from where it was.
    await show(tester, text);
    expect(render.sidewaysOf(1), 60);
  });

  testWidgets('a code line scrolled in the source wraps in the text', (
    tester,
  ) async {
    final text = '```\n${List.filled(40, 'word').join(' ')}\n```';
    await show(tester, text, look: MdLook.source);
    final render = mdGridUnder(tester, grid);
    final node = render.mdLayout!.line(1).node;
    expect(render.mdLayout!.sideways(node), isTrue);
    final cell = render.cellSize;
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(
      pointer.hover(tester.getTopLeft(grid) + Offset(40, cell.height * 1.5)),
    );
    await tester.sendEventToBinding(pointer.scroll(const Offset(200, 0)));
    await tester.pump();
    expect(render.sidewaysOf(node), greaterThan(0));
    await show(tester, text);
    final shown = mdGridUnder(tester, grid);
    final code = shown.mdLayout!.line(0).node;
    expect(shown.mdLayout!.sideways(code), isFalse);
    expect(shown.sidewaysOf(code), 0);
    expect(mdGridDrawn(tester, grid).first, startsWith('word word'));
  });

  testWidgets("a quote's bar is the font's line, as a table's frame is", (
    tester,
  ) async {
    await show(tester, '> one  \n> two');
    final render = mdGridUnder(tester, grid);
    expect(mdGridDrawn(tester, grid), ['│ one', '│ two']);
    // The font's │ joins from line to line and is as light or as heavy as
    // the face chosen: nothing is painted beside the text.
    expect(render, isNot(paints..rect()));
  });

  testWidgets("a table's frames are the font's, in the text's face", (
    tester,
  ) async {
    await show(tester, '| a |\n|---|\n| b |');
    final render = mdGridUnder(tester, grid);
    expect(mdGridDrawn(tester, grid).first, startsWith('┌'));
    // The font's box lines join from line to line and are as light or as
    // heavy as the face chosen; only the quote's bar is painted.
    expect(render, isNot(paints..rect()));
  });

  group("a file's changes", () {
    testWidgets('number the file\'s lines, a sign by a change, none on a '
        'removed line', (tester) async {
      final diff = MdDiff.of('one\ntwo\nthree\n', 'one\nTWO\nthree\nfour\n');
      await show(
        tester,
        diff.text,
        look: MdLook.source,
        plain: true,
        diff: diff,
      );
      expect(mdGridDrawn(tester, grid), ['one', 'two', 'TWO', 'three', 'four']);
      expect(mdGridUnder(tester, grid).numbers, [
        '1  ',
        '  -',
        '2 +',
        '3  ',
        '4 +',
      ]);
    });

    testWidgets('an empty line added or removed is on its ground, from the '
        'edge, under its number too', (tester) async {
      // The review of task 27's design, finding 9: a line's ground is its
      // source line's, not its characters'.
      final diff = MdDiff.of('a\n\nb\n', 'a\nb\n\n');
      await show(
        tester,
        diff.text,
        look: MdLook.source,
        plain: true,
        diff: diff,
      );
      expect(diff.kinds, [
        MdChange.kept,
        MdChange.removed,
        MdChange.kept,
        MdChange.added,
      ]);
      final rows = await groundsOf(tester, rows: 4, at: [2, 30]);
      final kept = rows[0];
      for (final column in [0, 1]) {
        final removed = rows[1][column], added = rows[3][column];
        expect(removed, isNot(kept[column]));
        expect(added, isNot(kept[column]));
        expect(red(removed), greaterThan(green(removed)), reason: 'red');
        expect(green(added), greaterThan(red(added)), reason: 'green');
      }
      expect(rows[2], kept, reason: 'a kept line has no ground');
    });

    testWidgets('a line wrapped is on its ground on each of its lines', (
      tester,
    ) async {
      final long = List.filled(40, 'word').join(' ');
      final diff = MdDiff.of('a\n', 'a\n$long\n');
      await show(
        tester,
        diff.text,
        look: MdLook.source,
        plain: true,
        diff: diff,
        size: const Size(300, 400),
      );
      expect(mdGridUnder(tester, grid).numbers.take(3), ['1  ', '2 +', '   ']);
      final rows = await groundsOf(tester, rows: 3, at: [2]);
      expect(rows[2], rows[1], reason: 'the line it wraps into');
      expect(rows[2], isNot(rows[0]));
    });
  });

  testWidgets("a title's underline runs on under its spaces", (tester) async {
    // The owner's TODO.md, 2026-11-11: «линия подчёркивания сейчас
    // разрывается между словами». A space is not drawn, and Flutter draws
    // no underline under a space alone.
    await show(tester, '# one two');
    expect(mdGridDrawn(tester, grid), ['one two']);
    final cell = mdGridUnder(tester, grid).cellSize;
    final origin = tester.getTopLeft(grid);
    final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
    final bounds = Offset.zero & tester.view.physicalSize;
    final pixels = (await tester.runAsync(() async {
      final image = await layer.toImage(bounds);
      final data = await image.toByteData();
      image.dispose();
      return data;
    }))!;
    final width = bounds.width.toInt();
    int at(double x, double y) =>
        pixels.getUint32((y.toInt() * width + x.toInt()) * 4);
    int inked(int column) {
      final x = origin.dx + RenderMdGrid.inset + (column + 0.5) * cell.width;
      final empty = origin.dx + RenderMdGrid.inset + 30.5 * cell.width;
      var count = 0;
      for (var y = origin.dy; y < origin.dy + cell.height; y++) {
        if (at(x, y) != at(empty, y)) count++;
      }
      return count;
    }

    expect(inked(2), greaterThan(0), reason: 'the e');
    expect(inked(3), greaterThan(0), reason: 'the space between the words');
  });

  testWidgets('a selection is one ground, no seams between its cells', (
    tester,
  ) async {
    // The owner's question of 2026-11-11 after the selection went solid:
    // «почему появились полосы?». A cell a fraction of a pixel wide left a
    // seam of the ground between two cells' grounds.
    tester.view
      ..physicalSize = const Size(600, 400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.07)),
          child: Material(
            child: MdGridView(
              text: 'mmmm mmmm mmmm',
              look: MdLook.text,
              links: links,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await chord(tester, LogicalKeyboardKey.keyA);
    await tester.pump();
    final cell = mdGridUnder(tester, grid).cellSize;
    expect(cell.width, isNot(cell.width.roundToDouble()), reason: 'a fraction');
    final origin = tester.getTopLeft(grid);
    final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
    final bounds = Offset.zero & tester.view.physicalSize;
    final pixels = (await tester.runAsync(() async {
      final image = await layer.toImage(bounds);
      final data = await image.toByteData();
      image.dispose();
      return data;
    }))!;
    final width = bounds.width.toInt();
    final y = (origin.dy + 1).toInt();
    final from = (origin.dx + RenderMdGrid.inset + 1).ceil();
    final to = (origin.dx + RenderMdGrid.inset + 14 * cell.width - 1).floor();
    final ground = pixels.getUint32((y * width + from) * 4);
    final seams = [
      for (var x = from; x < to; x++)
        if (pixels.getUint32((y * width + x) * 4) != ground) x,
    ];
    expect(seams, isEmpty);
  });

  /// Scrolls the grid to its [line].
  Future<void> scrollTo(WidgetTester tester, int line) async {
    final cell = mdGridUnder(tester, grid).cellSize;
    tester
        .state<ScrollableState>(
          find.descendant(of: grid, matching: find.byType(Scrollable)),
        )
        .position
        .jumpTo(line * cell.height);
    await tester.pump();
  }

  // «убери докручивание скролла в беседе и в задачах до высоты символа»
  // (the owner, 2026-11-29): no view goes on to a line after a scroll.
  testWidgets('a scroll rests where it ends', (tester) async {
    await show(tester, paragraphs(400, 'абзац'));
    final line = mdGridUnder(tester, grid).cellSize.height;
    final position = tester
        .state<ScrollableState>(
          find.descendant(of: grid, matching: find.byType(Scrollable)),
        )
        .position;
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(pointer.hover(tester.getCenter(grid)));
    await tester.sendEventToBinding(pointer.scroll(Offset(0, 10.3 * line)));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(position.pixels, moreOrLessEquals(10.3 * line));
  });

  testWidgets('a new width keeps the text at the top', (tester) async {
    // The owner's word of 2026-11-11: a place in the text, not a scroll,
    // «чтобы при изменении ширины вернуться туда же».
    final text = [for (var i = 0; i < 400; i++) 'w$i'].join(' ');
    await show(tester, text);
    await scrollTo(tester, 10);
    final top = mdGridDrawn(tester, grid).first.split(' ').first;
    await show(tester, text, size: const Size(300, 400));
    expect(mdGridDrawn(tester, grid).first.split(' '), contains(top));
    await show(tester, text);
    expect(mdGridDrawn(tester, grid).first.split(' '), contains(top));
  });

  testWidgets('the other look keeps the text at the top', (tester) async {
    // Two blank lines between paragraphs in the source, one in the text.
    final text = [for (var i = 0; i < 100; i++) 'p$i'].join('\n\n\n');
    await show(tester, text);
    await scrollTo(tester, 40);
    expect(mdGridDrawn(tester, grid).first, 'p20');
    await show(tester, text, look: MdLook.source);
    expect(mdGridDrawn(tester, grid).first, 'p20');
  });

  /// Task 490: the source's first line is the table's header, and the text
  /// draws a frame over it.
  testWidgets('the text of a file begun with a table opens at its frame', (
    tester,
  ) async {
    final text = '| a | b |\n|---|---|\n| 1 | 2 |\n\n${paragraphs(100, 'x')}';
    await show(tester, text, look: MdLook.source);
    await show(tester, text);
    expect(mdGridUnder(tester, grid).viewTop, 0);
    expect(mdGridDrawn(tester, grid).first, startsWith('┌'));
  });

  testWidgets('shrink-wraps up to maxHeight', (tester) async {
    await show(tester, 'a  \nb', maxHeight: 320);
    final cell = mdGridUnder(tester, grid).cellSize;
    expect(tester.getSize(grid).height, cell.height * 2);
    await show(tester, paragraphs(100, 'x'), maxHeight: 320);
    expect(tester.getSize(grid).height, 320);
  });

  // The owner's word of 2026-11-12: «снизу пусть всегда будет пустая
  // строка, чтобы ни промпт ни ответ не прижимались к низу».
  testWidgets('blank lines asked for under the text are its own', (
    tester,
  ) async {
    await show(tester, 'a  \nb', maxHeight: 320, endLines: 1);
    final cell = mdGridUnder(tester, grid).cellSize;
    expect(tester.getSize(grid).height, cell.height * 3);
  });

  // «после состояния агента в беседе пространство в 10 строк. кнопка
  // "перейти вниз" переходит в самый низ. но надо сделать так, чтобы при
  // узком окне состояние и строка над ним не уходили за верхнюю границу»
  // (the owner, 2026-11-27).
  testWidgets('the room under the text goes as far as the first line under '
      'it stays at the top', (tester) async {
    final text = paragraphs(100, 'x');
    // Tall enough: the end is the room's.
    await show(tester, text, endLines: 4, endRoom: 2);
    var drawn = mdGridUnder(tester, grid);
    var line = drawn.cellSize.height;
    var lines = drawn.mdLayout!.lineCount;
    expect(drawn.textEnd, (lines + 4) * line - drawn.size.height);
    expect(drawn.textEnd, lessThan(lines * line));

    // Shorter than the lines under the text: their first at the top.
    await show(
      tester,
      text,
      size: const Size(600, 50),
      endLines: 4,
      endRoom: 2,
    );
    drawn = mdGridUnder(tester, grid);
    line = drawn.cellSize.height;
    lines = drawn.mdLayout!.lineCount;
    expect(drawn.size.height, lessThan(4 * line));
    expect(drawn.textEnd, lines * line);
    final position = tester
        .state<ScrollableState>(
          find.descendant(of: grid, matching: find.byType(Scrollable)),
        )
        .position;
    expect(position.maxScrollExtent, lines * line, reason: 'and no further');

    // Without room, the end is the lines' as before.
    await show(tester, text, size: const Size(600, 50), endLines: 4);
    drawn = mdGridUnder(tester, grid);
    expect(drawn.textEnd, (lines + 4) * line - drawn.size.height);
  });

  // «полосу прокрутки из беседы можно убрать. её заменяет окно на карте»
  // (the owner, 2026-11-27).
  testWidgets('the view stands a scrollbar on the desktop unless told not '
      'to', (tester) async {
    final scrollbar = find.byWidgetPredicate((w) => w is RawScrollbar);
    await show(tester, paragraphs(100, 'x'));
    expect(scrollbar, findsOneWidget);
    await show(tester, paragraphs(100, 'x'), scrollbar: false);
    expect(scrollbar, findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  // The owner's word of 2026-11-12: «лишний отступ слева. текст теперь
  // в 3-х, а не 2-х символах от края». A conversation's mark stands at the
  // edge, as Claude Code's ⏺ does in the console, its text two cells in.
  testWidgets('a page of frames has no inset: its marks are at the edge', (
    tester,
  ) async {
    await show(tester, 'a');
    expect(mdGridUnder(tester, grid).side, RenderMdGrid.inset);
    await show(tester, 'a', frames: const [MdFrame(start: 0, mark: '⏺')]);
    final drawn = mdGridUnder(tester, grid);
    expect(drawn.side, 0);
    expect(drawn.textWidth, drawn.size.width);
  });

  // «почему у ответов отступ справа?» (the owner, 2026-11-16): a page of
  // frames is laid out in whole cells, and what of the width is less than
  // a cell goes to its times, which end at the edge.
  testWidgets('a frame\'s time ends at the right edge, past the whole '
      'cells', (tester) async {
    await show(
      tester,
      'one',
      size: const Size(303, 400),
      frames: const [MdFrame(start: 0, mark: '⏺', aside: '18:55')],
    );
    final render = mdGridUnder(tester, grid);
    final cell = render.cellSize.width;
    expect(303 % cell, greaterThan(1), reason: 'a part of a cell left over');
    final spans = <(double, double)>[];
    expect(
      render,
      paints..everything((method, arguments) {
        if (method == #drawParagraph) {
          final left = (arguments[1]! as Offset).dx;
          final paragraph = arguments[0]! as ui.Paragraph;
          spans.add((left, left + paragraph.maxIntrinsicWidth));
        }
        return true;
      }),
    );
    spans.sort((a, b) => a.$1.compareTo(b.$1));
    expect(spans.last.$2, moreOrLessEquals(303, epsilon: 0.001));
    expect(spans.first.$1, 0, reason: 'its mark at the left edge');
    expect(spans[1].$1, moreOrLessEquals(2 * cell, epsilon: 0.001));
  });

  // Task 249, «что это за значок под звездочкой»: the blank a tracker's
  // offer leaves under its presses, U+2800, which the owner's console font
  // lacks, came out of macOS's Apple Braille Outline as six rings under the
  // star of the recommended press.
  testWidgets('a blank braille cell keeps its place and draws '
      'nothing', (tester) async {
    await show(tester, 'a⠀b\n\n⠀');
    final render = mdGridUnder(tester, grid);
    final cell = render.cellSize.width;
    final lefts = <double>[];
    expect(
      render,
      paints..everything((method, arguments) {
        if (method == #drawParagraph) lefts.add((arguments[1]! as Offset).dx);
        return true;
      }),
    );
    lefts.sort();
    expect(lefts, hasLength(2), reason: 'a and b, no blank cell');
    expect(lefts.last - lefts.first, moreOrLessEquals(2 * cell));
  });

  testWidgets('a line runs on under a blank braille cell as under '
      'a space', (tester) async {
    List<double> drawnLefts() {
      final lefts = <double>[];
      expect(
        mdGridUnder(tester, grid),
        paints..everything((method, arguments) {
          if (method == #drawParagraph) {
            lefts.add((arguments[1]! as Offset).dx);
          }
          return true;
        }),
      );
      return lefts..sort();
    }

    await show(tester, '~~a b~~');
    final space = drawnLefts();
    await show(tester, '~~a⠀b~~');
    expect(space, hasLength(3), reason: 'a, the space\'s line, b');
    expect(drawnLefts(), space);
  });

  // Task 35: a dense log took the raster 10 to 24 ms a frame, a paragraph
  // and a ground's rect drawn for each cell, out of sight too.
  group('a screen draws', () {
    /// The rects and the paragraphs the grid drew last, the paragraphs'
    /// lefts in order, and the stretch of the line each covers.
    ({int rects, List<double> lefts, List<(double, double)> spans}) drawnOps(
      WidgetTester tester,
    ) {
      var rects = 0;
      final spans = <(double, double)>[];
      expect(
        mdGridUnder(tester, grid),
        paints..everything((method, arguments) {
          if (method == #drawRect) rects++;
          if (method == #drawParagraph) {
            final left = (arguments[1]! as Offset).dx;
            final paragraph = arguments[0]! as ui.Paragraph;
            spans.add((left, left + paragraph.maxIntrinsicWidth));
          }
          return true;
        }),
      );
      spans.sort((a, b) => a.$1.compareTo(b.$1));
      return (
        rects: rects,
        lefts: [for (final (left, _) in spans) left],
        spans: spans,
      );
    }

    testWidgets('a rect for a run of cells in one ground', (tester) async {
      final read = mdAnsiRead(
        '\x1b[41mred ground\x1b[0m plain \x1b[42mgreen\x1b[0m\n'
        '\x1b[41mred\x1b[0m',
      )!;
      await show(
        tester,
        read.text,
        look: MdLook.source,
        plain: true,
        looks: read.looks,
      );
      expect(drawnOps(tester).rects, 3, reason: 'two on the first line');
    });

    testWidgets('a rect for a line\'s run of the selection', (tester) async {
      await show(tester, 'one two three\n\nfour five');
      await chord(tester, LogicalKeyboardKey.keyA);
      expect(mdGridUnder(tester, grid).selection?.isEmpty, isFalse);
      expect(drawnOps(tester).rects, 2, reason: 'one a line, none between');
    });

    testWidgets('a rect for a run of a match found', (tester) async {
      await show(tester, 'one two three two one');
      final render = mdGridUnder(tester, grid);
      render.found = const [(start: 4, end: 7), (start: 14, end: 17)];
      await tester.pump();
      expect(drawnOps(tester).rects, 2);
    });

    // The review of task 502: the last part of an emoji of joined ones,
    // found alone, was counted and lit nowhere.
    testWidgets('a match within an emoji of joined parts lights it whole', (
      tester,
    ) async {
      await show(tester, 'a\u{1F469}\u{200D}\u{1F4BB}b');
      final render = mdGridUnder(tester, grid);
      render
        ..found = const [(start: 4, end: 6)]
        ..foundShown = const (start: 4, end: 6);
      await tester.pump();
      expect(
        render,
        paints..rect(
          rect: Rect.fromLTWH(
            render.left + render.cellSize.width,
            0,
            2 * render.cellSize.width,
            render.cellSize.height,
          ),
        ),
      );
    });

    // The review of task 35, round 1: the ANSI ground's run across the
    // line was drawn at its end, over the first match drawn before it.
    testWidgets('the runs of grounds keep the order of a cell\'s grounds', (
      tester,
    ) async {
      final read = mdAnsiRead('\x1b[44mfoo xx foo\x1b[0m')!;
      await show(
        tester,
        read.text,
        look: MdLook.source,
        plain: true,
        looks: read.looks,
      );
      final render = mdGridUnder(tester, grid);
      render
        ..found = const [(start: 0, end: 3), (start: 7, end: 10)]
        ..foundShown = const (start: 7, end: 10)
        ..selection = const MdSelection(2, 8);
      await tester.pump();
      final drawn = <(Rect, Color)>[];
      expect(
        render,
        paints..everything((method, arguments) {
          if (method == #drawRect) {
            drawn.add((arguments[0]! as Rect, (arguments[1]! as Paint).color));
          }
          return true;
        }),
      );
      // The colours over each cell of the line, its only one, in the order
      // drawn.
      final cell = render.cellSize.width;
      final over = [
        for (var u = 0; u < 10; u++)
          [
            for (final (rect, colour) in drawn)
              if (rect.left < render.left + (u + 0.5) * cell &&
                  rect.right > render.left + (u + 0.5) * cell)
                colour,
          ],
      ];
      final ansi = over[4].first;
      final chosen = over[4].last;
      final found = over[0].firstWhere((colour) => colour != ansi);
      final shown = over[9].firstWhere((colour) => colour != ansi);
      expect({ansi, found, shown, chosen}, hasLength(4), reason: '$over');
      expect(over, [
        [ansi, found],
        [ansi, found],
        [ansi, found, chosen],
        [ansi, chosen],
        [ansi, chosen],
        [ansi, chosen],
        [ansi, chosen],
        [ansi, shown, chosen],
        [ansi, shown],
        [ansi, shown],
      ]);
    });

    // Task 35, step c: the owner's log, its lines wrapped and with no
    // grounds, still drew a paragraph a cell, thousands a frame.
    testWidgets('a paragraph for a run of a line\'s characters in one ink', (
      tester,
    ) async {
      final words = [for (var i = 0; i < 120; i++) 'w${i * 7919 % 1000}x']
          .join(' ');
      final read = mdAnsiRead(
        '$words\n'
        '\x1b[31mred words\x1b[0m plain \x1b[1;32mbold green\x1b[0m',
      )!;
      await show(
        tester,
        read.text,
        look: MdLook.source,
        plain: true,
        looks: read.looks,
      );
      final render = mdGridUnder(tester, grid);
      final lines = render.drawn.length;
      final cells = render.drawn.join().replaceAll(' ', '').length;
      expect(lines, greaterThan(10), reason: 'the words wrapped');
      expect(cells, greaterThan(500));
      expect(
        drawnOps(tester).lefts,
        hasLength(lines - 1 + 3),
        reason:
            'of $cells characters, a paragraph a line of the words; '
            'red words, plain, bold green',
      );
    });

    // A line of more characters drawn a cell each than the glyphs keep: the
    // ones it laid out first, in sight, are still to be drawn when the last
    // push them out (the codex review of task 35, round 2).
    testWidgets('a line of more glyphs than are kept draws them all', (
      tester,
    ) async {
      final line = String.fromCharCodes([
        for (var i = 0; i < MdGlyphs.keep + 104; i++) 0x4E00 + i,
      ]);
      await show(
        tester,
        line,
        size: const Size(420, 300),
        look: MdLook.source,
        language: 'json',
      );
      expect(tester.takeException(), isNull);
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('no glyph of a code line out of sight on either side', (
      tester,
    ) async {
      final line = [for (var i = 0; i < 40; i++) 'word$i'].join(' ');
      await show(
        tester,
        line,
        size: const Size(300, 200),
        look: MdLook.source,
        language: 'json',
      );
      final render = mdGridUnder(tester, grid);
      final cell = render.cellSize.width;
      expect(render.mdLayout!.sideways(0), isTrue);
      final seen = (300 / cell).ceil();
      void cellsInSight() {
        final spans = drawnOps(tester).spans;
        var drawnCells = 0.0;
        for (final (left, right) in spans) {
          drawnCells += (right - left) / cell;
        }
        expect(
          drawnCells,
          lessThanOrEqualTo(seen + 2.001),
          reason: 'of ${line.length} cells, $seen are seen',
        );
        // Each glyph in sight is drawn: a word's every cell there, in
        // a paragraph of its own or of its run.
        final x = render.left - render.sidewaysOf(0);
        for (var u = 0; u < line.length; u++) {
          final left = x + u * cell;
          if (line[u] == ' ' || left + cell <= render.left || left >= 300) {
            continue;
          }
          expect(
            spans.any(
              (drawn) => drawn.$1 < left + 0.001 && drawn.$2 > left + 0.001,
            ),
            isTrue,
            reason: 'the cell of ${line[u]} at $left',
          );
        }
      }

      cellsInSight();
      final pointer = TestPointer(1, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(
        pointer.hover(tester.getTopLeft(grid) + const Offset(40, 8)),
      );
      await tester.sendEventToBinding(pointer.scroll(const Offset(500, 0)));
      await tester.pump();
      expect(render.sidewaysOf(0), 500);
      cellsInSight();
    });
  });

  // The owner's TODO.md, 2026-11-15: «в истории выделение сейчас выделяет
  // и левые отступы. в консоли и сводке отступы не выделяются. исправь»;
  // and the same day, «время в истории не надо выделять».
  testWidgets('a selection from words paints no frame mark, no indent and no '
      'time around the words of a line', (tester) async {
    catchCopies(tester);
    await show(
      tester,
      'one ${'word ' * 30}\n\ntwo',
      size: const Size(300, 400),
      frames: const [
        MdFrame(start: 0, mark: '⏺', aside: '18:55'),
        MdFrame(start: 160, mark: '⏺', aside: '18:56'),
      ],
    );
    final render = mdGridUnder(tester, grid);
    final cell = render.cellSize;
    final corner = tester.getTopLeft(grid);
    final gesture = await tester.startGesture(
      corner + Offset(MdFrame.lead * cell.width + 1, cell.height / 2),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveTo(
      corner + Offset(render.size.width - 1, render.size.height - 1),
    );
    await gesture.up();
    await tester.pump();
    expect(render.selection?.isEmpty, isFalse);
    expect(render.drawn.length, greaterThan(3), reason: 'a wrapped entry');
    final painted = <Rect>[];
    expect(
      render,
      paints..everything((method, arguments) {
        if (method == #drawRect) painted.add(arguments.first! as Rect);
        return true;
      }),
    );
    expect(painted, isNotEmpty);
    // The page has no inset of its own: its text starts after the lead.
    final text = MdFrame.lead * render.cellSize.width;
    // The time stands on the right of a frame's first line, two cells off
    // the line's end.
    final time = render.size.width - '18:55'.length * render.cellSize.width;
    for (final rect in painted) {
      expect(rect.left, greaterThanOrEqualTo(text - 0.001), reason: '$rect');
      if (rect.top < render.cellSize.height) {
        expect(rect.right, lessThanOrEqualTo(time + 0.001), reason: '$rect');
      }
    }
    await chord(tester, LogicalKeyboardKey.keyC);
    expect(copied, startsWith('one word'));
    expect(copied, endsWith('\n\ntwo'));
    expect(copied, isNot(contains('18:5')));
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  ScrollPosition scrolled(WidgetTester tester) => tester
      .state<ScrollableState>(
        find.descendant(of: grid, matching: find.byType(Scrollable)),
      )
      .position;

  // The owner's word of 2026-11-12: «если история сдвинута наверх, то
  // сохранять позицию в истории и добавить кнопку как в claude: Jump to
  // bottom (click)».
  testWidgets('a view at its end says when it leaves it and comes back', (
    tester,
  ) async {
    final ends = <bool>[];
    await show(tester, paragraphs(100, 'x'), followEnd: true, onEnd: ends.add);
    await tester.pump();
    final position = scrolled(tester);
    expect(position.pixels, position.maxScrollExtent);
    position.jumpTo(0);
    await tester.pump();
    expect(ends, [false]);
    tester.state<MdGridViewState>(grid).toEnd();
    await tester.pump();
    expect(position.pixels, position.maxScrollExtent);
    expect(ends, [false, true]);
  });

  // The reader opens a row of the tracker's feed there (task 449): it stays
  // under the pointer, and the next words that come are followed again.
  testWidgets('a view at its end holds its place through one text when told '
      'to', (tester) async {
    await show(tester, paragraphs(100, 'x'), followEnd: true);
    await tester.pump();
    final position = scrolled(tester);
    final end = position.pixels;
    tester.state<MdGridViewState>(grid).holdNextText();
    await show(tester, paragraphs(120, 'x'), followEnd: true);
    await tester.pump();
    expect(position.pixels, end);
    expect(position.maxScrollExtent, greaterThan(end));

    tester.state<MdGridViewState>(grid).toEnd();
    await tester.pump();
    await show(tester, paragraphs(140, 'x'), followEnd: true);
    await tester.pump();
    expect(position.pixels, position.maxScrollExtent);
  });

  // «не показывать кнопку "Перейти вниз" на последних пустых строках»
  // (the owner's task 87): History's room under its agent's state, the
  // feed's under its actions.
  testWidgets('a view is at its end but for the room with only the room out '
      'of sight', (tester) async {
    final ends = <bool>[];
    final roomEnds = <bool>[];
    final text = paragraphs(100, 'x');
    await show(
      tester,
      text,
      endLines: 4,
      endRoom: 2,
      followEnd: true,
      onEnd: ends.add,
      onRoomEnd: roomEnds.add,
    );
    await tester.pump();
    final view = tester.state<MdGridViewState>(grid);
    final line = mdGridUnder(tester, grid).cellSize.height;
    final position = scrolled(tester);
    final end = position.maxScrollExtent;
    expect(view.atRoomEnd, isTrue);

    // The room alone under the bottom: no way down, though the place is
    // kept there, off the end.
    position.jumpTo(end - 2 * line);
    await tester.pump();
    expect(view.atRoomEnd, isTrue);
    expect(roomEnds, isEmpty);
    expect(view.atEnd, isFalse);
    expect(ends, [false]);

    // A line before the room under it: the way down.
    position.jumpTo(end - 2 * line - 2);
    await tester.pump();
    expect(view.atRoomEnd, isFalse);
    expect(roomEnds, [false]);

    // A view too short for the room: the lines before it, on the bottom.
    await show(
      tester,
      text,
      size: const Size(600, 50),
      endLines: 4,
      endRoom: 2,
      followEnd: true,
    );
    final drawn = mdGridUnder(tester, grid);
    final lines = drawn.mdLayout!.lineCount;
    final short = scrolled(tester);
    short.jumpTo((lines + 2) * line - drawn.size.height);
    await tester.pump();
    expect(tester.state<MdGridViewState>(grid).atRoomEnd, isTrue);
    short.jumpTo((lines + 2) * line - drawn.size.height - 2);
    await tester.pump();
    expect(tester.state<MdGridViewState>(grid).atRoomEnd, isFalse);
  });

  // The review of task 87: the end but for the room moves with the layout,
  // and no scroll told it: a text grown or cut, a view sized.
  testWidgets('the end but for the room is told when the layout moves it', (
    tester,
  ) async {
    final roomEnds = <bool>[];
    Future<void> at(String text, {double height = 400, bool endHolds = true}) =>
        show(
          tester,
          text,
          size: Size(600, height),
          endLines: 4,
          endRoom: 2,
          followEnd: true,
          endHolds: endHolds,
          onRoomEnd: roomEnds.add,
        );
    final text = paragraphs(100, 'x');
    await at(text);
    final line = mdGridUnder(tester, grid).cellSize.height;
    final position = scrolled(tester);
    position.jumpTo(position.maxScrollExtent - line);
    await tester.pump();
    final view = tester.state<MdGridViewState>(grid);
    expect(view.atRoomEnd, isTrue);
    expect(roomEnds, isEmpty);

    // A paragraph more under the bottom: words there now.
    await at('$text\n\ny');
    await tester.pump();
    expect(view.atEnd, isFalse);
    expect(view.atRoomEnd, isFalse);
    expect(roomEnds, [false]);

    // Cut back: the room alone again.
    await at(text);
    await tester.pump();
    expect(view.atRoomEnd, isTrue);
    expect(roomEnds, [false, true]);

    // Words under the bottom, then the view grown down over them.
    await at(text, endHolds: false);
    position.jumpTo(position.maxScrollExtent - 4 * line);
    await tester.pump();
    expect(roomEnds, [false, true, false]);
    await at(text, height: 400 + 2 * line, endHolds: false);
    await tester.pump();
    expect(view.atRoomEnd, isTrue);
    expect(roomEnds, [false, true, false, true]);
  });

  // The owner's word of 2026-11-12 on the History drawer: «плашка, т.е.
  // не верх, а низ является началом для текста. т.е. и при увеличении, и при
  // уменьшении текст резко идёт за плашкой».
  testWidgets('a view held by its bottom keeps the text by it as it is sized', (
    tester,
  ) async {
    final text = paragraphs(100, 'x');
    Future<void> at(double height) => show(
      tester,
      text,
      size: Size(600, height),
      followEnd: true,
      endHolds: true,
    );
    await at(400);
    await tester.pump();
    final position = scrolled(tester);
    expect(position.pixels, position.maxScrollExtent);
    for (final height in [300.0, 380.0, 200.0]) {
      await at(height);
      expect(position.pixels, position.maxScrollExtent, reason: 'at $height');
      expect(tester.hasRunningAnimations, isFalse, reason: 'at once');
    }
    position.jumpTo(position.maxScrollExtent / 2);
    await tester.pump();
    final bottom = position.pixels + position.viewportDimension;
    for (final height in [350.0, 150.0]) {
      await at(height);
      expect(
        position.pixels + position.viewportDimension,
        bottom,
        reason: 'scrolled up, the line at the bottom stays at $height',
      );
    }
  });

  testWidgets('a view that follows its end opens where it was left', (
    tester,
  ) async {
    await show(tester, paragraphs(100, 'x'), followEnd: true, place: 0);
    await tester.pump();
    final position = scrolled(tester);
    expect(position.pixels, 0);
    expect(position.maxScrollExtent, greaterThan(0));
  });

  testWidgets('a new width lays out anew', (tester) async {
    final text = [for (var i = 0; i < 30; i++) 'слово$i'].join(' ');
    await show(tester, text);
    final wide = mdGridDrawn(tester, grid);
    await show(tester, text, size: const Size(300, 400));
    final narrow = mdGridDrawn(tester, grid);
    expect(narrow.length, greaterThan(wide.length));
    expect(narrow.join(' '), wide.join(' '));
  });

  testWidgets('drag selects and Cmd-C copies', (tester) async {
    catchCopies(tester);
    await show(tester, '**первая** строка\n\nвторая строка\n\nтретья');
    final drag = await tester.startGesture(
      at(tester, 0, 0.1),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveTo(at(tester, 2, 40));
    await drag.up();
    await tester.pump();
    await chord(tester, LogicalKeyboardKey.keyC);
    expect(copied, 'первая строка\n\nвторая строка');
    await chord(tester, LogicalKeyboardKey.keyC, alt: true);
    expect(copied, '**первая** строка\n\nвторая строка');
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  // Task 488.
  testWidgets('Edit → Select All and Copy are the page\'s keys', (
    tester,
  ) async {
    catchCopies(tester);
    await show(tester, '**первая** строка\n\nвторая строка');
    await tester.tapAt(at(tester, 0, 0.1), kind: PointerDeviceKind.mouse);
    await tester.pump(kDoubleTapTimeout);
    expect(editFromMenu('selectAll'), isTrue);
    await tester.pump();
    expect(editFromMenu('copy'), isTrue);
    expect(copied, 'первая строка\n\nвторая строка');
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('Cmd-A selects the whole text', (tester) async {
    catchCopies(tester);
    await show(tester, '**первая** строка\n\nвторая строка\n\nтретья');
    await chord(tester, LogicalKeyboardKey.keyA);
    await chord(tester, LogicalKeyboardKey.keyC);
    expect(copied, 'первая строка\n\nвторая строка\n\nтретья');
    await chord(tester, LogicalKeyboardKey.keyC, alt: true);
    expect(copied, '**первая** строка\n\nвторая строка\n\nтретья');
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('double click takes a word, triple a paragraph', (tester) async {
    catchCopies(tester);
    await show(tester, 'один два три\nчетыре');
    final word = at(tester, 0, 5.5);
    await tester.tapAt(word, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(word, kind: PointerDeviceKind.mouse);
    await tester.pump();
    await chord(tester, LogicalKeyboardKey.keyC);
    expect(copied, 'два');
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(word, kind: PointerDeviceKind.mouse);
    await tester.pump();
    await chord(tester, LogicalKeyboardKey.keyC);
    expect(copied, 'один два три четыре');
    await tester.pump(const Duration(seconds: 1));
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('a drag past the edge scrolls', (tester) async {
    await show(tester, paragraphs(2000, 'абзац'));
    final render = mdGridUnder(tester, grid);
    final drag = await tester.startGesture(
      at(tester, 0, 0.1),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveTo(at(tester, 3, 2));
    await tester.pump();
    final before = render.selection!.end;
    await drag.moveTo(tester.getBottomLeft(grid) + const Offset(20, 30));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await drag.up();
    await tester.pump();
    expect(mdGridDrawn(tester, grid).first, isNot('абзац 0'));
    expect(render.selection!.end, greaterThan(before));
  });

  // Task 35, the owner's word of 2026-12-14: «при перемотке за ползунок
  // почему-то начинает за ним выделяться текст».
  group('the scrollbar', () {
    /// The box the view's scrollbar paints in, its painter in front.
    RenderCustomPaint barBox(WidgetTester tester) {
      RenderCustomPaint? found;
      void visit(RenderObject object) {
        if (found != null) return;
        if (object is RenderCustomPaint &&
            object.foregroundPainter is ScrollbarPainter) {
          found = object;
          return;
        }
        object.visitChildren(visit);
      }

      visit(tester.renderObject(grid));
      return found ?? (throw StateError('No scrollbar under the view'));
    }

    /// A point on the scrollbar's thumb at the view's top: the mouse
    /// comes over it first, so that the bar shows, as it does in the app.
    Future<(TestGesture, Offset)> overThumb(WidgetTester tester) async {
      final thumb = tester.getTopRight(grid) + const Offset(-3, 6);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: thumb - const Offset(40, 0));
      await mouse.moveTo(thumb);
      await tester.pumpAndSettle();
      final box = barBox(tester);
      final painter = box.foregroundPainter! as ScrollbarPainter;
      expect(
        painter.hitTestOnlyThumbInteractive(
          box.globalToLocal(thumb),
          PointerDeviceKind.mouse,
        ),
        isTrue,
        reason: 'the point is on the thumb',
      );
      return (mouse, thumb);
    }

    testWidgets('a drag of the thumb scrolls and selects nothing', (
      tester,
    ) async {
      await show(tester, paragraphs(2000, 'абзац'));
      final render = mdGridUnder(tester, grid);
      final (mouse, thumb) = await overThumb(tester);
      await mouse.down(thumb);
      await tester.pump();
      for (var i = 1; i <= 5; i++) {
        await mouse.moveTo(thumb + Offset(0, 20.0 * i));
        await tester.pump();
      }
      await mouse.up();
      await tester.pumpAndSettle();
      expect(scrolled(tester).pixels, greaterThan(0));
      expect(render.selection, isNull);
      await mouse.removePointer();
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('presses on the thumb count as no clicks', (tester) async {
      await show(tester, paragraphs(2000, 'абзац'));
      final render = mdGridUnder(tester, grid);
      final (mouse, thumb) = await overThumb(tester);
      final text = at(tester, 0, 2);
      // The text clicked, the thumb pressed twice and the text clicked
      // again, all at once: neither a word under the thumb is taken nor
      // one on the text, whose second click is a first one.
      await tester.tapAt(text, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 2; i++) {
        await mouse.down(thumb);
        await mouse.up();
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(render.selection, isNull);
      await tester.tapAt(text, kind: PointerDeviceKind.mouse);
      await tester.pump();
      expect(render.selection, isNull);
      await mouse.removePointer();
      await tester.pump(const Duration(seconds: 1));
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('a drag on the text beside the bar still selects', (
      tester,
    ) async {
      await show(tester, paragraphs(2000, 'абзац'));
      final render = mdGridUnder(tester, grid);
      final (mouse, thumb) = await overThumb(tester);
      final box = barBox(tester);
      final beside = thumb - const Offset(16, 0);
      expect(
        (box.foregroundPainter! as ScrollbarPainter).hitTest(
          box.globalToLocal(beside),
        ),
        isFalse,
        reason: 'the point is off the bar',
      );
      await mouse.down(beside);
      await tester.pump();
      await mouse.moveTo(at(tester, 4, 3));
      await tester.pump();
      await mouse.up();
      await tester.pump();
      expect(scrolled(tester).pixels, 0);
      expect(render.selection?.isEmpty, isFalse);
      await mouse.removePointer();
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('a view with none selects at its edge', (tester) async {
      await show(tester, paragraphs(2000, 'абзац'), scrollbar: false);
      final render = mdGridUnder(tester, grid);
      final edge = tester.getTopRight(grid) + const Offset(-3, 6);
      final drag = await tester.startGesture(
        edge,
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveTo(at(tester, 4, 3));
      await tester.pump();
      await drag.up();
      await tester.pump();
      expect(scrolled(tester).pixels, 0);
      expect(render.selection?.isEmpty, isFalse);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    // Task 35: on a log of 20 and 140 thousand lines the view stood while
    // the thumb was still held and moved, «лагает тяга ползунка». A drag
    // of the thumb down a long text moves the view at each step till its
    // end, whatever the view is told on the way.
    group('down a long log', () {
      String log(int count, {int from = 0}) => [
        for (var i = from; i < from + count; i++)
          '2026-12-14 10:00:00 [info] line $i of the log, a few words more',
      ].join('\n');

      /// Drags the thumb down from the view's top in steps of [step], [dx]
      /// sideways at each, calling [midway] at step [at]: the view moves
      /// at each step till its end, and gets there.
      Future<void> dragDown(
        WidgetTester tester, {
        double step = 2,
        double dx = 0,
        int at = -1,
        Future<void> Function()? midway,
      }) async {
        final (mouse, thumb) = await overThumb(tester);
        await mouse.down(thumb);
        await tester.pump();
        final position = scrolled(tester);
        var last = position.pixels;
        var reached = false;
        final steps = (tester.getSize(grid).height / step).ceil() + 20;
        for (var i = 1; i <= steps && !reached; i++) {
          if (i == at) await midway!();
          await mouse.moveTo(thumb + Offset(i.isOdd ? dx : 0, step * i));
          await tester.pump();
          final pixels = scrolled(tester).pixels;
          final most = scrolled(tester).maxScrollExtent;
          expect(
            pixels,
            greaterThan(last),
            reason: 'the view moves at step $i, at $last of $most',
          );
          last = pixels;
          reached = pixels >= most;
        }
        expect(reached, isTrue, reason: 'the drag takes the view to its end');
        await mouse.up();
        await tester.pump();
        await mouse.removePointer();
      }

      testWidgets('moves the view at each step', (tester) async {
        await show(tester, log(20000), plain: true);
        await dragDown(tester);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('moves it with the mouse a little sideways too', (
        tester,
      ) async {
        await show(tester, log(20000), plain: true);
        await dragDown(tester, dx: 3);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('moves it on when the view above is built again', (
        tester,
      ) async {
        final text = log(20000);
        await show(tester, text, plain: true);
        await dragDown(
          tester,
          at: 40,
          midway: () => show(tester, text, plain: true),
        );
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('moves it on when the log is written on', (tester) async {
        final text = log(20000);
        await show(tester, text, plain: true);
        await dragDown(
          tester,
          at: 40,
          midway: () =>
              show(tester, '$text\n${log(5000, from: 20000)}', plain: true),
        );
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('moves it on when a followed log is written on', (
        tester,
      ) async {
        final text = log(20000);
        await show(tester, text, plain: true, followEnd: true, place: 0);
        await dragDown(
          tester,
          at: 40,
          midway: () => show(
            tester,
            '$text\n${log(5000, from: 20000)}',
            plain: true,
            followEnd: true,
            place: 0,
          ),
        );
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
    });
  });

  testWidgets('Esc lets a selection go, then dismisses', (tester) async {
    var dismissed = 0;
    tester.view
      ..physicalSize = const Size(600, 400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final busy = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: MdGridView(
            text: 'один два',
            look: MdLook.text,
            links: links,
            onBusy: busy.add,
            onDismiss: () => dismissed++,
          ),
        ),
      ),
    );
    final drag = await tester.startGesture(
      at(tester, 0, 0.1),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveTo(at(tester, 0, 3));
    await drag.up();
    await tester.pump();
    expect(busy, [true]);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(mdGridUnder(tester, grid).selection, isNull);
    expect(busy, [true, false]);
    expect(dismissed, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(dismissed, 1);
  });

  testWidgets('the menu copies either way', (tester) async {
    catchCopies(tester);
    await show(tester, '**один** два');
    final drag = await tester.startGesture(
      at(tester, 0, 0.1),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveTo(at(tester, 0, 3.9));
    await drag.up();
    await tester.pump();
    await tester.tapAt(
      at(tester, 0, 1),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    expect(find.text('Copy Text'), findsOneWidget);
    await tester.tap(find.text('Copy Markdown'));
    await tester.pumpAndSettle();
    expect(copied, '**один**');
    await tester.tapAt(
      at(tester, 0, 1),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy Text'));
    await tester.pumpAndSettle();
    expect(copied, 'один');
  });

  // TODO.md, the owner's: «можем мы при попытке выделить внешний текст
  // вместе с таблицей сразу выделять всю таблицу?».
  group('text and a table', () {
    // Drawn, the lines are
    //
    // 0 above
    // 1
    // 2 ┌─────┬─────┐
    // 3 │ one │ two │
    // 4 ├─────┼─────┤
    // 5 │ три │ два │
    // 6 └─────┴─────┘
    // 7
    // 8 below
    const text =
        'above\n'
        '\n'
        '| one | two |\n'
        '|---|---|\n'
        '| три | два |\n'
        '\n'
        'below\n';

    MdNode table(WidgetTester tester) => mdGridUnder(
      tester,
      grid,
    ).mdLayout!.doc.nodes.firstWhere((node) => node.kind == MdNodeKind.table);

    Future<TestGesture> drag(
      WidgetTester tester,
      (int, double) from,
      List<(int, double)> to,
    ) async {
      final gesture = await tester.startGesture(
        at(tester, from.$1, from.$2),
        kind: PointerDeviceKind.mouse,
      );
      for (final (line, column) in to) {
        await gesture.moveTo(at(tester, line, column));
        await tester.pump();
      }
      return gesture;
    }

    testWidgets('a drag from text above into a table takes it whole', (
      tester,
    ) async {
      catchCopies(tester);
      await show(tester, text);
      final gesture = await drag(tester, (0, 2.1), [(3, 3.5), (5, 3.5)]);
      await gesture.up();
      await tester.pump();
      final selection = mdGridUnder(tester, grid).selection!;
      expect(selection.start, 2);
      expect(selection.end, table(tester).end);
      await chord(tester, LogicalKeyboardKey.keyC);
      expect(copied, startsWith('ove\n\n┌'));
      expect(copied, endsWith('┘'));
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('a drag from text below up into a table takes it whole, its '
        'top frame too', (tester) async {
      catchCopies(tester);
      await show(tester, text);
      final gesture = await drag(tester, (8, 3.1), [(5, 3.5)]);
      await gesture.up();
      await tester.pump();
      final selection = mdGridUnder(tester, grid).selection!;
      expect(selection.start, table(tester).start);
      await chord(tester, LogicalKeyboardKey.keyC);
      expect(
        copied,
        '┌─────┬─────┐\n'
        '│ one │ two │\n'
        '├─────┼─────┤\n'
        '│ три │ два │\n'
        '└─────┴─────┘\n'
        '\n'
        'bel',
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('a drag from the words of a cell out of the table takes it '
        'whole, and back in lets it go', (tester) async {
      await show(tester, text);
      final gesture = await drag(tester, (5, 2.1), [(8, 2.1)]);
      expect(mdGridUnder(tester, grid).selection!.start, table(tester).start);
      await gesture.moveTo(at(tester, 5, 4.1));
      await tester.pump();
      final selection = mdGridUnder(tester, grid).selection!;
      expect(selection.end - selection.start, 2, reason: 'one cell again');
      await gesture.up();
      await tester.pump();
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  });

  group('cells', () {
    // Drawn, the lines are
    //
    // 0 above
    // 1
    // 2 ┌───────────┬───────┬───────┐
    // 3 │ Файл      │ Строк │ Автор │
    // 4 ├───────────┼───────┼───────┤
    // 5 │ main.dart │ 120   │ я     │
    // 6 │ app.dart  │ 45    │ агент │
    // 7 └───────────┴───────┴───────┘
    const example =
        'above\n'
        '\n'
        '| Файл | Строк | Автор |\n'
        '|---|---|---|\n'
        '| main.dart | 120 | я |\n'
        '| app.dart | 45 | агент |\n';
    const top = 2, header = 3, body1 = 5;

    Set<MdCell> cells(WidgetTester tester) => mdGridUnder(tester, grid).cells;

    Future<void> press(
      WidgetTester tester,
      Offset where, {
      bool command = false,
      int buttons = kPrimaryButton,
    }) async {
      if (command) await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.tapAt(
        where,
        kind: PointerDeviceKind.mouse,
        buttons: buttons,
      );
      if (command) await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump(const Duration(milliseconds: 500));
    }

    Future<void> shiftChord(WidgetTester tester) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
    }

    final macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

    // The owner's words of 2026-11-11: «углы и перекрестия между ячейками -
    // вся таблица; вертикальная линия слева, справа, между ячейками -
    // строка; горизонтальная линия сверху, снизу, между ячейками - столбец».
    testWidgets('an upright takes its row, a line across its column, a '
        'corner all', (tester) async {
      await show(tester, example);
      const rule = 4, bottom = 7;
      Future<Set<MdCell>> at_(int line, double column) async {
        await press(tester, at(tester, 0, 1));
        expect(cells(tester), isEmpty);
        await press(tester, at(tester, line, column));
        return cells(tester);
      }

      Set<MdCell> row(int row) => {
        for (final column in [0, 1, 2]) (row: row, column: column),
      };
      Set<MdCell> column(int column) => {
        for (final row in [0, 1, 2]) (row: row, column: column),
      };
      expect(await at_(header, 0.5), row(0), reason: 'the header is a row');
      expect(await at_(body1, 12.5), row(1), reason: 'an upright between');
      expect(await at_(body1 + 1, 28.5), row(2), reason: 'the right one');
      expect(await at_(top, 5.5), column(0), reason: 'the top');
      expect(await at_(rule, 15.5), column(1), reason: 'the rule');
      expect(await at_(bottom, 24.5), column(2), reason: 'the bottom');
      for (final (line, x) in [
        (top, 0.5),
        (top, 12.5),
        (rule, 20.5),
        (rule, 0.5),
        (bottom, 28.5),
      ]) {
        expect(await at_(line, x), hasLength(9), reason: 'corner $line,$x');
      }
    }, variant: macOS);

    // The owner's word of 2026-11-11: «хочется иметь возможность выделить
    // сразу несколько строк без Cmd - нажать и провести указатель вниз, как
    // сейчас ячейки». A line across does so with columns.
    testWidgets('a drag from an upright takes the rows it goes over', (
      tester,
    ) async {
      await show(tester, example);
      const rule = header + 1, body2 = body1 + 1, bottom = body1 + 2;
      Set<MdCell> rows(List<int> rows) => {
        for (final row in rows)
          for (final column in [0, 1, 2]) (row: row, column: column),
      };
      Set<MdCell> columns(List<int> columns) => {
        for (final row in [0, 1, 2])
          for (final column in columns) (row: row, column: column),
      };
      Future<void> drag(List<Offset> path) async {
        final mouse = await tester.startGesture(
          path.first,
          kind: PointerDeviceKind.mouse,
        );
        for (final to in path.skip(1)) {
          await mouse.moveTo(to);
          await tester.pump();
        }
        await mouse.up();
        await tester.pump(const Duration(milliseconds: 500));
      }

      await drag([at(tester, body1, 0.5), at(tester, body2, 0.5)]);
      expect(cells(tester), rows([1, 2]), reason: 'down the left frame');
      await drag([
        at(tester, body2, 28.5),
        at(tester, rule, 15.5),
        at(tester, header, 6.5),
      ]);
      expect(cells(tester), rows([0, 1, 2]), reason: 'up, over the cells');
      await drag([at(tester, body1, 12.5), at(tester, header, 3.5)]);
      expect(cells(tester), rows([0, 1]), reason: 'from an upright between');
      await drag([
        at(tester, top, 5.5),
        at(tester, top, 15.5),
        at(tester, bottom, 15.5),
      ]);
      expect(cells(tester), columns([0, 1]), reason: 'a line across, sideways');
      await drag([at(tester, top, 0.5), at(tester, body2, 3.5)]);
      expect(cells(tester), hasLength(9), reason: 'a corner takes all still');
      expect(mdGridUnder(tester, grid).selection, isNull);
    }, variant: macOS);

    // The owner's screenshot of 2026-11-11: a drag over the upright selected
    // the text up to the next cell's.
    testWidgets('a drag of words onto the frame keeps to its cell', (
      tester,
    ) async {
      await show(tester, example);
      final drag = await tester.startGesture(
        at(tester, body1, 2.1),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveTo(at(tester, body1, 10.5));
      await tester.pump();
      final inCell = mdGridUnder(tester, grid).selection;
      expect(inCell?.isEmpty, isFalse);
      await drag.moveTo(at(tester, body1, 12.5));
      await tester.pump();
      expect(mdGridUnder(tester, grid).selection, inCell);
      expect(cells(tester), isEmpty);
      await drag.moveTo(at(tester, body1, 13.5));
      await tester.pump();
      expect(cells(tester), {(row: 1, column: 0), (row: 1, column: 1)});
      await drag.up();
      await tester.pump(const Duration(milliseconds: 500));
    }, variant: macOS);

    // TODO.md, the owner's: «не пойму, что выделяет тройное нажатие
    // в таблице. думаю, оно должно выделять ячейку».
    testWidgets('a triple click on the words of a cell takes the cell', (
      tester,
    ) async {
      await show(tester, example);
      for (var i = 0; i < 3; i++) {
        await tester.tapAt(
          at(tester, body1, 4.5),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pump(const Duration(milliseconds: 500));
      expect(cells(tester), {(row: 1, column: 0)});
      expect(mdGridUnder(tester, grid).selection, isNull);
    }, variant: macOS);

    // The owner's words of 2026-11-11: «сделай выделение в ячейке
    // заголовка точно таким же, как в обычной ячейке».
    testWidgets('a header cell is chosen as a body cell is', (tester) async {
      await show(tester, example);
      await press(tester, at(tester, header, 3.5));
      expect(cells(tester), isEmpty, reason: 'its words');
      await press(tester, at(tester, header, 8.5));
      expect(cells(tester), {(row: 0, column: 0)}, reason: 'beside them');
      await press(tester, at(tester, header, 18.5), command: true);
      expect(cells(tester), {(row: 0, column: 0), (row: 0, column: 1)});
    }, variant: macOS);

    // TODO.md, the owner's, 2026-11-11: «сделай, чтобы при выделении
    // таблиц линии тоже выделялись», then «при выделении строки и ячейки
    // не выделяй верхнюю и нижнюю рамки», «только боковые». A chosen cell
    // is lit to the bars beside it; a line across, only where cells are
    // chosen over and under it: a whole column lights its top and bottom.
    testWidgets("a chosen cell's frame is lit with it", (tester) async {
      await show(tester, example);
      final render = mdGridUnder(tester, grid);
      final cell = render.cellSize;
      const rule = header + 1, body2 = body1 + 1, bottom = body1 + 2;

      /// The columns painted on each line, as the grounds cover them.
      Map<int, Set<int>> lit() {
        final painted = <int, Set<int>>{};
        expect(
          render,
          paints..everything((method, arguments) {
            if (method != #drawRect) return true;
            final rect = arguments.first! as Rect;
            final line = (rect.top / cell.height).round();
            final from = ((rect.left - RenderMdGrid.inset) / cell.width)
                .round();
            final to = ((rect.right - RenderMdGrid.inset) / cell.width).round();
            painted.putIfAbsent(line, () => {}).addAll([
              for (var x = from; x < to; x++) x,
            ]);
            return true;
          }),
        );
        return painted;
      }

      Set<int> columns(int from, int to) => {
        for (var x = from; x <= to; x++) x,
      };

      // `│ main.dart │ Строк │ Автор │`: the columns' bars at 0, 12, 20, 28.
      await press(tester, at(tester, body1, 11.5));
      expect(cells(tester), {(row: 1, column: 0)});
      expect(lit(), {body1: columns(0, 12)}, reason: 'a cell: its bars');

      await press(tester, at(tester, header, 19.5));
      expect(cells(tester), {(row: 0, column: 1)});
      expect(lit(), {header: columns(12, 20)}, reason: 'a header cell');

      await press(tester, at(tester, body2, 28.5));
      expect(cells(tester), hasLength(3));
      expect(lit(), {body2: columns(0, 28)}, reason: 'a row: its bars');

      await press(tester, at(tester, top, 15.5));
      expect(cells(tester), hasLength(3));
      expect(lit(), {
        for (final line in [top, header, rule, body1, body2, bottom])
          line: columns(12, 20),
      }, reason: 'a column: its lines across too');
    }, variant: macOS);

    // The owner's task 91: a table with a wrapped row draws a rule between
    // its body rows. The rule is a line across as the header's is: a press
    // on it takes its column, and it is lit with the cells over and under
    // it.
    testWidgets('a rule between wrapped rows takes its column and is lit '
        'with it', (tester) async {
      await show(
        tester,
        '| a | b |\n|---|---|\n| x | y |\n'
        '| z | one two three four five six seven eight nine ten |\n'
        '| w | v |',
        size: const Size(200, 400),
      );
      final render = mdGridUnder(tester, grid);
      final layout = render.mdLayout!;
      final cell = render.cellSize;
      final lines = [for (var i = 0; i < layout.lineCount; i++) i];
      final inner = lines.firstWhere((i) {
        final table = layout.line(i).table;
        return table?.edge == MdTableEdge.rule && table!.row == 1;
      });
      final span = layout.line(inner).table!.columns[1];

      Set<int> litOn(int line) {
        final painted = <int>{};
        expect(
          render,
          paints..everything((method, arguments) {
            if (method != #drawRect) return true;
            final rect = arguments.first! as Rect;
            if ((rect.top / cell.height).round() != line) return true;
            final from = ((rect.left - RenderMdGrid.inset) / cell.width)
                .round();
            final to = ((rect.right - RenderMdGrid.inset) / cell.width).round();
            painted.addAll([for (var x = from; x < to; x++) x]);
            return true;
          }),
        );
        return painted;
      }

      await press(tester, at(tester, inner, span.textStart + 0.5));
      expect(cells(tester), {
        for (final row in [0, 1, 2, 3]) (row: row, column: 1),
      }, reason: 'a line across takes its column');
      expect(litOn(inner), {
        for (var x = span.start; x <= span.end; x++) x,
      }, reason: 'lit with the cells over and under it');

      final body = lines.firstWhere(
        (i) => layout.line(i).table?.edge == MdTableEdge.body,
      );
      await press(tester, at(tester, body, span.end - 0.5));
      expect(cells(tester), {(row: 1, column: 1)});
      expect(litOn(inner), isEmpty, reason: 'no cell under it chosen');

      // Rows 2 and 3 chosen: the rule between them is lit, the one over
      // them not — not the header's and the first row's cells.
      int bodyOf(int row) => lines.firstWhere((i) {
        final table = layout.line(i).table;
        return table?.edge == MdTableEdge.body && table!.row == row;
      });
      final between = lines.firstWhere((i) {
        final table = layout.line(i).table;
        return table?.edge == MdTableEdge.rule && table!.row == 2;
      });
      await press(tester, at(tester, bodyOf(2), span.end - 0.5));
      await press(tester, at(tester, bodyOf(3), span.end - 0.5), command: true);
      expect(cells(tester), {(row: 2, column: 1), (row: 3, column: 1)});
      expect(litOn(between), {
        for (var x = span.start; x <= span.end; x++) x,
      }, reason: 'the cells over and under it chosen');
      expect(litOn(inner), isEmpty, reason: 'only the one under it chosen');
    }, variant: macOS);

    // The owner's words of 2026-11-11: «двойное нажатие в ячейке на самом
    // правом слове выделяет слово и "│ " ячейки справа».
    testWidgets('a word at the end of a cell is painted alone, not the frame '
        'after it', (tester) async {
      await show(tester, example);
      for (var i = 0; i < 2; i++) {
        await tester.tapAt(
          at(tester, body1, 14.5),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pump(const Duration(milliseconds: 500));
      final render = mdGridUnder(tester, grid);
      expect(mdCopyShown(render.mdLayout!, render.selection!), '120');
      final painted = <Rect>[];
      expect(
        render,
        paints..everything((method, arguments) {
          if (method == #drawRect) painted.add(arguments.first! as Rect);
          return true;
        }),
      );
      final width = render.cellSize.width;
      expect(
        painted.fold(0.0, (sum, rect) => sum + rect.width) / width,
        moreOrLessEquals(3),
      );
    }, variant: macOS);

    // TODO.md, the owner's: «сейчас нельзя выделить текст внутри
    // заголовка. надо сделать».
    testWidgets('a drag or a double click in a header cell selects its '
        'text', (tester) async {
      await show(tester, example);
      final drag = await tester.startGesture(
        at(tester, header, 2.1),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveTo(at(tester, header, 5.5));
      await drag.up();
      await tester.pump(const Duration(milliseconds: 500));
      expect(cells(tester), isEmpty);
      expect(mdGridUnder(tester, grid).selection?.isEmpty, isFalse);

      await tester.tapAt(
        at(tester, header, 3.5),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(
        at(tester, header, 3.5),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(cells(tester), isEmpty);
      final word = mdGridUnder(tester, grid).selection!;
      expect(word.end - word.start, 'Файл'.length);
    }, variant: macOS);

    testWidgets('a press on the left frame of a row takes the row', (
      tester,
    ) async {
      await show(tester, example);
      await press(tester, at(tester, body1, 0.5));
      expect(cells(tester), {
        (row: 1, column: 0),
        (row: 1, column: 1),
        (row: 1, column: 2),
      });
    }, variant: macOS);

    testWidgets('a press beside the text of a cell takes the cell', (
      tester,
    ) async {
      await show(tester, example);
      await press(tester, at(tester, body1, 25.5));
      expect(cells(tester), {(row: 1, column: 2)});
    }, variant: macOS);

    testWidgets('a drag inside one cell selects text, not cells', (
      tester,
    ) async {
      await show(tester, example);
      final drag = await tester.startGesture(
        at(tester, body1, 2.1),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveTo(at(tester, body1, 8.5));
      await drag.up();
      await tester.pump();
      expect(cells(tester), isEmpty);
      expect(mdGridUnder(tester, grid).selection?.isEmpty, isFalse);
    }, variant: macOS);

    testWidgets('a drag across a cell boundary turns to cells', (tester) async {
      await show(tester, example);
      final drag = await tester.startGesture(
        at(tester, body1, 4.5),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveTo(at(tester, body1, 8.5));
      await tester.pump();
      expect(mdGridUnder(tester, grid).selection?.isEmpty, isFalse);
      await drag.moveTo(at(tester, body1 + 1, 22.5));
      await drag.up();
      await tester.pump();
      expect(cells(tester), {
        for (final row in [1, 2])
          for (final column in [0, 1, 2]) (row: row, column: column),
      });
      expect(mdGridUnder(tester, grid).selection, isNull);
    }, variant: macOS);

    testWidgets('Cmd-presses add and take columns', (tester) async {
      catchCopies(tester);
      await show(tester, example);
      await press(tester, at(tester, top, 3.5), command: true);
      await press(tester, at(tester, top, 22.5), command: true);
      await chord(tester, LogicalKeyboardKey.keyC);
      expect(
        copied,
        '┌───────────┬───────┐\n'
        '│ Файл      │ Автор │\n'
        '├───────────┼───────┤\n'
        '│ main.dart │ я     │\n'
        '│ app.dart  │ агент │\n'
        '└───────────┴───────┘',
      );
      await press(tester, at(tester, top, 3.5), command: true);
      expect(cells(tester), {
        (row: 0, column: 2),
        (row: 1, column: 2),
        (row: 2, column: 2),
      });
      await press(tester, at(tester, body1, 14.5), command: true);
      expect(cells(tester), hasLength(4));
    }, variant: macOS);

    testWidgets('Cmd-C, Cmd-Shift-C and Cmd-Option-C on cells', (tester) async {
      catchCopies(tester);
      await show(tester, example);
      await press(tester, at(tester, top, 3.5));
      await chord(tester, LogicalKeyboardKey.keyC);
      expect(
        copied,
        '┌───────────┐\n'
        '│ Файл      │\n'
        '├───────────┤\n'
        '│ main.dart │\n'
        '│ app.dart  │\n'
        '└───────────┘',
      );
      await shiftChord(tester);
      expect(copied, 'Файл\nmain.dart\napp.dart');
      await chord(tester, LogicalKeyboardKey.keyC, alt: true);
      expect(
        copied,
        '| Файл      |\n|-----------|\n| main.dart |\n| app.dart  |',
      );
    }, variant: macOS);

    testWidgets('the menu over cells offers three copies', (tester) async {
      catchCopies(tester);
      await show(tester, example);
      await press(tester, at(tester, body1, 0.5));
      await press(tester, at(tester, body1, 4), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('Copy as Table'), findsOneWidget);
      expect(find.text('Copy Markdown'), findsOneWidget);
      await tester.tap(find.text('Copy Content'));
      await tester.pumpAndSettle();
      expect(copied, 'main.dart 120 я');
      expect(cells(tester), hasLength(3));
    }, variant: macOS);

    testWidgets('Esc and a press outside let the cells go', (tester) async {
      await show(tester, example);
      await press(tester, at(tester, header, 0.5));
      expect(cells(tester), isNotEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(cells(tester), isEmpty);
      await press(tester, at(tester, header, 0.5));
      expect(cells(tester), isNotEmpty);
      await press(tester, at(tester, 0, 2));
      expect(cells(tester), isEmpty);
    }, variant: macOS);

    testWidgets('a table rewritten under a drag chooses no cells of the old', (
      tester,
    ) async {
      await show(tester, example);
      final drag = await tester.startGesture(
        at(tester, body1, 4.5),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveTo(at(tester, body1, 22.5));
      await tester.pump();
      expect(cells(tester), isNotEmpty);
      await show(tester, 'above\n\n| a |\n|---|\n| b |\n');
      expect(cells(tester), isEmpty);
      await drag.moveTo(at(tester, header, 3.5));
      await tester.pump();
      await drag.up();
      await tester.pump();
      expect(cells(tester), isEmpty);
    }, variant: macOS);
  });

  group('links', () {
    late Directory room;
    late String dir;
    late List<String> tabbed;
    late List<Uri> opened;
    late ConsoleLinks fileLinks;

    setUp(() {
      room = Directory.systemTemp.createTempSync('saqlume-md-grid');
      dir = room.path;
      tabbed = [];
      opened = [];
      fileLinks =
          ConsoleLinks(
              opener: _Opener(opened),
              home: dir,
              hostNames: const {},
              note: (_) {},
              beep: () {},
            )
            ..tab = (path, {line, at, from}) {
              tabbed.add(path);
              return true;
            };
    });

    tearDown(() => room.deleteSync(recursive: true));

    Future<void> showFile(
      WidgetTester tester,
      String text, {
      String? folder,
      String? fileFolder,
      Size size = const Size(600, 400),
      MdLook look = MdLook.text,
      bool Function(String address)? ownsAddress,
      ValueChanged<String>? onAddress,
      List<MdFrame> frames = const [],
      bool findable = false,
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
          home: Material(
            child: MdGridView(
              text: text,
              frames: frames,
              look: look,
              links: fileLinks,
              folder: folder ?? dir,
              fileFolder: fileFolder,
              ownsAddress: ownsAddress,
              onAddress: onAddress,
              findable: findable,
            ),
          ),
        ),
      );
      await tester.pump();
    }

    Future<void> cmdTap(WidgetTester tester, Offset where) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.tapAt(where, kind: PointerDeviceKind.mouse);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump(const Duration(milliseconds: 500));
    }

    final macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

    testWidgets('Cmd-click on a path in plain text opens it', (tester) async {
      File('$dir/docs/b.md').createSync(recursive: true);
      await showFile(tester, 'docs/b.md\n');
      await cmdTap(tester, at(tester, 0, 2.5));
      expect(tabbed, ['$dir/docs/b.md']);
    }, variant: macOS);

    // Task 517: a badge opened its picture and never where it leads.
    testWidgets('Cmd-click on a picture in a link opens the link', (
      tester,
    ) async {
      File('$dir/a.png').createSync();
      const text = '[![build](a.png)](https://ci.dev)\n';
      await showFile(tester, text);
      await cmdTap(tester, at(tester, 0, 2.5));
      expect(opened, [Uri.parse('https://ci.dev')]);
      expect(tabbed, isEmpty);

      // The source has both addresses: each of them opens its own.
      opened.clear();
      await showFile(tester, text, look: MdLook.source, fileFolder: dir);
      await cmdTap(tester, at(tester, 0, text.indexOf('a.png') + 1.5));
      expect(tabbed, ['$dir/a.png']);
      expect(opened, isEmpty);
      await cmdTap(tester, at(tester, 0, text.indexOf('ci.dev') + 1.5));
      expect(opened, [Uri.parse('https://ci.dev')]);
      expect(tabbed, hasLength(1));
    }, variant: macOS);

    // The owner on 2026-12-23: a list of files in a code block did not open
    // by a whole path with spaces and `—` in it, and `~/…` in backticks did.
    testWidgets('Cmd-click on a line of a code block opens its path', (
      tester,
    ) async {
      final paths = [
        for (final name in ['как обновить перевод', 'как сменить перевод'])
          '$dir/Downloads/HisBible — $name.jpg',
      ];
      for (final path in paths) {
        File(path).createSync(recursive: true);
      }
      await showFile(
        tester,
        'Все картинки:\n\n```\n${paths.join('\n')}\n```\n',
        size: const Size(3000, 400),
      );
      final drawn = mdGridDrawn(tester, find.byType(MdGridView));
      for (final path in paths) {
        final row = drawn.indexWhere((line) => line.contains(path));
        expect(row, isNot(-1), reason: '$drawn');
        for (final word in ['Downloads', 'HisBible', 'перевод']) {
          tabbed.clear();
          final column = drawn[row].indexOf(word, drawn[row].indexOf(dir));
          await cmdTap(tester, at(tester, row, column + 0.5));
          expect(tabbed, [path], reason: word);
        }
      }
    }, variant: macOS);

    // «в подсказках не открывать ссылки и файлы» (the owner's task 66,
    // 2026-12-02): History's ways to go on stand in such frames.
    testWidgets('a frame without links draws, points and opens none', (
      tester,
    ) async {
      File('$dir/docs/b.md').createSync(recursive: true);
      // `see https://c.d and docs/b.md`: the address from column 4, the
      // path from 20, both after the frame's lead.
      const text = 'see https://c.d and docs/b.md\n';
      Offset atColumn(double column) {
        final grid = mdGridUnder(tester, find.byType(MdGridView));
        return tester.getTopLeft(find.byType(MdGridView)) +
            Offset(
              grid.left + (MdFrame.lead + column) * grid.cellSize.width,
              0.5 * grid.cellSize.height,
            );
      }

      bool inkedLink() => mdGridUnder(
        tester,
        find.byType(MdGridView),
      ).mdLayout!.line(0).inks.any((ink) => ink & MdInk.link != 0);

      await showFile(
        tester,
        text,
        frames: const [MdFrame(start: 0, mark: '›', links: false)],
      );
      expect(inkedLink(), isFalse, reason: 'drawn as words');
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: atColumn(8.5));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      expect(mdGridUnder(tester, find.byType(MdGridView)).pointed, isNull);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await cmdTap(tester, atColumn(8.5));
      await cmdTap(tester, atColumn(23.5));
      expect(opened, isEmpty);
      expect(tabbed, isEmpty);
      Future<void> rightAt(Offset where) async {
        await tester.tapAt(
          where,
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryButton,
        );
        await tester.pumpAndSettle();
      }

      await rightAt(atColumn(23.5));
      expect(find.text('Show in Finder'), findsNothing, reason: 'no file');

      // In a frame with links, the same words are links: the places hold.
      await showFile(
        tester,
        text,
        frames: const [MdFrame(start: 0, mark: '›')],
      );
      expect(inkedLink(), isTrue);
      await mouse.moveTo(atColumn(8.5));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      expect(mdGridUnder(tester, find.byType(MdGridView)).pointed, isNotNull);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await cmdTap(tester, atColumn(8.5));
      await cmdTap(tester, atColumn(23.5));
      expect(opened, [Uri.parse('https://c.d')]);
      expect(tabbed, ['$dir/docs/b.md']);
      await rightAt(atColumn(23.5));
      expect(find.text('Show in Finder'), findsOneWidget);
    }, variant: macOS);

    // «подчёркивай ссылку под Cmd, как в консоли», then «как консоль» (the
    // owner, 2026-11-13): Claude Code underlines the link under the mouse
    // in the console, Command or not, and Command puts the hand over it.
    testWidgets('a link under the mouse is underlined, Command adds a hand', (
      tester,
    ) async {
      const text = 'see [b](https://a.b) and https://c.d here\n';
      await showFile(tester, text);
      final grid = mdGridUnder(tester, find.byType(MdGridView));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      MouseCursor? cursor() =>
          RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1);
      String? pointed() => switch (grid.pointed) {
        null => null,
        final range => text.substring(range.start, range.end),
      };

      await mouse.addPointer(location: at(tester, 0, 4.5));
      await tester.pump();
      expect(pointed(), '[b](https://a.b)', reason: 'no Command');
      expect(cursor(), isNot(SystemMouseCursors.click));

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      expect(pointed(), '[b](https://a.b)');
      expect(cursor(), SystemMouseCursors.click);

      // `see b and https://c.d here`: the bare address from column 10.
      await mouse.moveTo(at(tester, 0, 12.5));
      await tester.pump();
      expect(pointed(), 'https://c.d');
      await mouse.moveTo(at(tester, 0, 7.5));
      await tester.pump();
      expect(pointed(), isNull, reason: 'between the links');
      expect(cursor(), isNot(SystemMouseCursors.click));

      await mouse.moveTo(at(tester, 0, 12.5));
      await tester.pump();
      expect(cursor(), SystemMouseCursors.click);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      expect(pointed(), 'https://c.d', reason: 'Command let go');
      expect(cursor(), isNot(SystemMouseCursors.click));

      await mouse.moveTo(at(tester, 3, 4.5));
      await tester.pump();
      expect(pointed(), isNull, reason: 'off the text');
    }, variant: macOS);

    // The owner's question of 2026-11-11, «можем сделать правой кнопкой на
    // файлах открывать меню: открыть во вкладке, открыть в редакторе,
    // показать в Finder? и в консоли, и в файлах?».
    testWidgets('the right button on a link offers its file over the copy', (
      tester,
    ) async {
      File('$dir/notes/docs/b.md').createSync(recursive: true);
      await showFile(
        tester,
        'see [b](docs/b.md) here\n',
        fileFolder: '$dir/notes',
      );
      Future<void> rightAt(Offset where) async {
        await tester.tapAt(
          where,
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryButton,
        );
        await tester.pumpAndSettle();
      }

      await rightAt(at(tester, 0, 4.5));
      expect(find.text('Open in Code Editor'), findsOneWidget);
      expect(find.text('Show in Finder'), findsOneWidget);
      // The owner's word of 2026-11-11: «если ничего не выделено, не
      // показывай меню и пункты копирования».
      expect(find.text('Copy Text'), findsNothing, reason: 'nothing chosen');
      // And «при нажатии в любом другом месте закрывай меню».
      await tester.tapAt(at(tester, 0, 0.5), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(find.text('Show in Finder'), findsNothing, reason: 'closed');
      await rightAt(at(tester, 0, 4.5));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(find.text('Show in Finder'), findsNothing, reason: 'window away');

      final drag = await tester.startGesture(
        at(tester, 0, 0.1),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveTo(at(tester, 0, 2.9));
      await drag.up();
      await tester.pump(const Duration(milliseconds: 500));
      await rightAt(at(tester, 0, 4.5));
      expect(
        tester.getTopLeft(find.text('Open in Tab')).dy,
        lessThan(tester.getTopLeft(find.text('Copy Text')).dy),
        reason: "the file's first",
      );
      await tester.tap(find.text('Open in Tab'));
      await tester.pumpAndSettle();
      expect(tabbed, ['$dir/notes/docs/b.md']);

      await tester.tapAt(at(tester, 0, 7.5), kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 500));
      await rightAt(at(tester, 0, 0.5));
      expect(find.byType(MenuItemButton), findsNothing, reason: 'no menu');
      expect(opened, isEmpty);
    }, variant: macOS);

    /// The design: «Относительный путь в ссылке считается от папки файла,
    /// как в Markdown; голый путь в тексте — так же, как в консоли».
    testWidgets("a bare path is read from the session's folder", (
      tester,
    ) async {
      File('$dir/lib/b.md').createSync(recursive: true);
      await showFile(
        tester,
        'see lib/b.md\n',
        folder: dir,
        fileFolder: '$dir/docs/records',
      );
      await cmdTap(tester, at(tester, 0, 6.5));
      expect(tabbed, ['$dir/lib/b.md']);
    }, variant: macOS);

    testWidgets("a link's relative path is the file's, asked about as the "
        "session's", (tester) async {
      final editor = _Editor();
      fileLinks.editor = editor;
      File('$dir/proj/lib/b.csv').createSync(recursive: true);
      File('$dir/other/c.csv').createSync(recursive: true);
      await showFile(
        tester,
        '[b](../lib/b.csv)\n\n[c](../../other/c.csv)\n',
        folder: '$dir/proj',
        fileFolder: '$dir/proj/docs',
      );
      await cmdTap(tester, at(tester, 0, 0.5));
      expect(editor.edited, ['$dir/proj/lib/b.csv']);
      expect(editor.asked, isEmpty);
      await cmdTap(tester, at(tester, 2, 0.5));
      expect(editor.asked, ['$dir/other/c.csv']);
    }, variant: macOS);

    testWidgets('a link in the text view opens by its hidden address', (
      tester,
    ) async {
      File('$dir/docs/b.md').createSync(recursive: true);
      await showFile(
        tester,
        'see [читать](b.md) here\n',
        fileFolder: '$dir/docs',
      );
      expect(mdGridDrawn(tester, grid).first, 'see читать here');
      await cmdTap(tester, at(tester, 0, 6.5));
      expect(tabbed, ['$dir/docs/b.md']);
    }, variant: macOS);

    // A file's name and its line, `notes.md:12`, has no scheme: the link
    // is read from the file's folder, as the links read a scheme (the
    // review of task 226, round 2). `notes.md:` was taken for one, and the
    // address was read from the session's folder.
    testWidgets("a link to a name and line opens the file's at the line", (
      tester,
    ) async {
      File('$dir/docs/notes.md').createSync(recursive: true);
      File('$dir/notes.md').createSync(recursive: true);
      final lines = <(String, int?)>[];
      fileLinks.tab = (path, {line, at, from}) {
        lines.add((path, line));
        return true;
      };
      await showFile(
        tester,
        'see [x](notes.md:12) here\n',
        fileFolder: '$dir/docs',
      );
      await cmdTap(tester, at(tester, 0, 4.5));
      expect(lines, [('$dir/docs/notes.md', 12)]);
    }, variant: macOS);

    testWidgets('a link in the source opens from any of its marks', (
      tester,
    ) async {
      File('$dir/docs/b.md').createSync(recursive: true);
      const text = 'see [читать](b.md) here\n';
      await showFile(
        tester,
        text,
        fileFolder: '$dir/docs',
        look: MdLook.source,
      );
      expect(mdGridDrawn(tester, grid).first, 'see [читать](b.md) here');
      // The words, the brackets, the address and its parentheses.
      for (final word in ['читать', '[', ']', '(', 'b.md', ')']) {
        tabbed.clear();
        final column = text.indexOf(word) + 0.5;
        await cmdTap(tester, at(tester, 0, column));
        expect(tabbed, ['$dir/docs/b.md'], reason: word);
      }
      // An emphasis around the link is no part of it.
      const bold = '**[читать](b.md)**\n';
      await showFile(
        tester,
        bold,
        fileFolder: '$dir/docs',
        look: MdLook.source,
      );
      tabbed.clear();
      await cmdTap(tester, at(tester, 0, 0.5));
      expect(tabbed, isEmpty);
      await cmdTap(tester, at(tester, 0, bold.indexOf(')') + 0.5));
      expect(tabbed, ['$dir/docs/b.md']);
    }, variant: macOS);

    testWidgets('Cmd-click on #anchor scrolls to its heading', (tester) async {
      await showFile(
        tester,
        [
          '[go](#far-away)',
          for (var i = 0; i < 80; i++) 'line $i',
          '# Far away',
          'after',
        ].join('\n\n'),
        size: const Size(600, 200),
      );
      expect(mdGridDrawn(tester, grid), isNot(contains('Far away')));
      await cmdTap(tester, at(tester, 0, 0.5));
      expect(mdGridDrawn(tester, grid), contains('Far away'));
      expect(mdGridDrawn(tester, grid).first, isNot('go'));
      expect(tabbed, isEmpty);
      expect(opened, isEmpty);
    }, variant: macOS);

    testWidgets('a link whose address the owner takes opens there', (
      tester,
    ) async {
      final taken = <String>[];
      await showFile(
        tester,
        '[#12 Fix](saqlume-task:12) and [b](b.md)\n',
        ownsAddress: (address) => address.startsWith('saqlume-task:'),
        onAddress: taken.add,
      );
      await cmdTap(tester, at(tester, 0, 5.5));
      expect(taken, ['saqlume-task:12']);
      expect(tabbed, isEmpty);
      expect(opened, isEmpty);
    }, variant: macOS);

    testWidgets('a plain click opens nothing', (tester) async {
      File('$dir/b.md').writeAsStringSync('');
      await showFile(tester, '[x](b.md)\n', fileFolder: dir);
      await tester.tapAt(at(tester, 0, 0.5), kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 500));
      expect(tabbed, isEmpty);
      expect(opened, isEmpty);
    }, variant: macOS);

    testWidgets(
      'Cmd-click on a link in a cell opens it, beside it takes the cell',
      (tester) async {
        File('$dir/b.md').writeAsStringSync('');
        await showFile(
          tester,
          '| f | g |\n|---|---|\n| [x](b.md) | y |\n',
          fileFolder: dir,
        );
        await cmdTap(tester, at(tester, 3, 2.5));
        expect(tabbed, ['$dir/b.md']);
        expect(mdGridUnder(tester, grid).cells, isEmpty);
        await cmdTap(tester, at(tester, 3, 4.5));
        expect(mdGridUnder(tester, grid).cells, {(row: 1, column: 0)});
        expect(tabbed, hasLength(1));
      },
      variant: macOS,
    );

    // The owner's question of 2026-11-11, «в файлах документации файлы
    // часто записаны без пути. мы может искать такие файлы в проекте
    // и предлагать открыть их?», and «надо и там, и там».
    // The owner, 2026-12-13, of a path in a session's Conversation: «меню
    // есть, жму «Показать в Finder» — ничего».
    testWidgets("a file's menu item does what it says when pressed", (
      tester,
    ) async {
      File('$dir/docs/b.md').createSync(recursive: true);
      final selected = <String>[];
      fileLinks = ConsoleLinks(
        opener: _Opener(opened, selected),
        home: dir,
        hostNames: const {},
        note: (_) {},
        beep: () {},
      );
      await showFile(tester, 'see docs/b.md here\n');

      await tester.tapAt(
        at(tester, 0, 7.5),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.text('Show in Finder'),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();

      expect(selected, ['$dir/docs/b.md']);
      expect(find.text('Show in Finder'), findsNothing, reason: 'closed');
    }, variant: macOS);

    testWidgets('a name without its folders is looked for in the project', (
      tester,
    ) async {
      Directory('$dir/.git').createSync();
      File('$dir/docs/b.md').createSync(recursive: true);
      File('$dir/lib/markdown/md_view.dart').createSync(recursive: true);
      final asked = <String>[];
      final editor = _Editor();
      fileLinks =
          ConsoleLinks(
              opener: _Opener(opened),
              home: dir,
              hostNames: const {},
              note: (_) {},
              beep: () {},
              find: (root, tail) async {
                asked.add(tail);
                return findInProjectNow(root, tail);
              },
            )
            ..tab = (path, {line, at, from}) {
              tabbed.add(path);
              return true;
            }
            ..editor = editor;
      await showFile(
        tester,
        'see b.md and md_view.dart:3 here\n',
        fileFolder: '$dir/docs/records',
      );

      // A Command-click opens the one file found.
      await cmdTap(tester, at(tester, 0, 5.5));
      expect(asked, ['b.md']);
      expect(tabbed, ['$dir/docs/b.md']);

      // The right button offers it.
      await tester.tapAt(
        at(tester, 0, 15.5),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      expect(asked.last, 'md_view.dart');
      expect(find.text('Open in Code Editor'), findsOneWidget);
      expect(find.text('Show in Finder'), findsOneWidget);
      await tester.tapAt(at(tester, 0, 0.5), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(find.text('Show in Finder'), findsNothing);

      // A file found is in the project, and opens without asking: the
      // owner on 2026-11-11, «на md_view.dart написал, что файл вне папки
      // сессии»; a code file in a tab, «1 по умолчанию у нас» (2026-11-22).
      await cmdTap(tester, at(tester, 0, 15.5));
      expect(tabbed.last, '$dir/lib/markdown/md_view.dart');
      expect(editor.edited, isEmpty);
      expect(editor.asked, isEmpty);

      // Several are offered by their paths from the project's folder.
      File('$dir/test/md_view.dart').createSync(recursive: true);
      await cmdTap(tester, at(tester, 0, 15.5));
      await tester.pumpAndSettle();
      expect(find.text('lib/markdown/md_view.dart'), findsOneWidget);
      await tester.tap(find.text('test/md_view.dart'));
      await tester.pumpAndSettle();
      expect(tabbed.last, '$dir/test/md_view.dart');
      expect(editor.asked, isEmpty);
    }, variant: macOS);

    // The owner on 2026-11-30: `linkedin.txt`, written under the folder of
    // its post with four more in the project, showed neither the menu nor
    // the beep, «добавь запись cmd-клика в журнал окна», and «пусть меню
    // ставит первым файл из папки, упомянутой в ответе выше».
    testWidgets('the menu puts first the folder named above, and the journal '
        'says what a Command-click did', (tester) async {
      Directory('$dir/.git').createSync();
      for (final post in ['2026-11-18-start', '2026-12-01-verify-3']) {
        File('$dir/posts/$post/linkedin.txt').createSync(recursive: true);
      }
      final journal = <String>[];
      fileLinks =
          ConsoleLinks(
              opener: _Opener(opened),
              home: '/Users/owner',
              hostNames: const {},
              note: journal.add,
              beep: () {},
              find: (root, tail) async => findInProjectNow(root, tail),
            )
            ..tab = (path, {line, at, from}) {
              tabbed.add(path);
              return true;
            };
      await showFile(
        tester,
        'All in `posts/2026-12-01-verify-3/`:\n'
        '\n'
        '- `linkedin.txt`: the post;\n'
        '\n'
        'no link here\n',
      );

      await cmdTap(tester, at(tester, 2, 5.5));
      await tester.pumpAndSettle();
      final named = find.text('posts/2026-12-01-verify-3/linkedin.txt');
      final other = find.text('posts/2026-11-18-start/linkedin.txt');
      expect(named, findsOneWidget);
      expect(other, findsOneWidget);
      expect(
        tester.getTopLeft(named).dy,
        lessThan(tester.getTopLeft(other).dy),
      );
      expect(journal, [
        matches(
          RegExp(
            r'^cmd-click: a name, 2 found in \d+ ms, a menu, '
            r'the first by a folder above$',
          ),
        ),
      ]);
      // Kinds and counts alone: the system's journal is public.
      expect(journal.single, isNot(contains('linkedin')));
      await tester.tapAt(at(tester, 0, 0.5), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();

      journal.clear();
      await cmdTap(tester, at(tester, 4, 3.5));
      expect(journal, ['cmd-click: no link']);
      expect(tabbed, isEmpty);
    }, variant: macOS);

    /// [fileLinks] that look for a name in the project, held while [gate]
    /// gives one to wait for; `md_view.dart` in two folders of it, and
    /// `docs/b.md` and `docs/one.md`.
    void findsInProject({Future<void>? Function()? gate}) {
      Directory('$dir/.git').createSync();
      for (final path in [
        'docs/b.md',
        'docs/one.md',
        'lib/md_view.dart',
        'test/md_view.dart',
      ]) {
        File('$dir/$path').createSync(recursive: true);
      }
      fileLinks =
          ConsoleLinks(
              opener: _Opener(opened),
              home: dir,
              hostNames: const {},
              note: (_) {},
              beep: () {},
              find: (root, tail) async {
                await gate?.call();
                return findInProjectNow(root, tail);
              },
            )
            ..tab = (path, {line, at, from}) {
              tabbed.add(path);
              return true;
            };
    }

    Future<void> rightAt(WidgetTester tester, Offset where) async {
      await tester.tapAt(
        where,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryButton,
      );
      await tester.pump(const Duration(milliseconds: 500));
    }

    // The right button's menu and the menu of files found stayed open under
    // Escape: the page had the keys, and Escape let the selection under the
    // menu go instead (proposal 86/4 of task 86's review).
    testWidgets('Escape closes a menu over the page before it lets the '
        'selection go', (tester) async {
      findsInProject();
      await showFile(
        tester,
        'see [b](docs/b.md) and md_view.dart here\n',
        fileFolder: dir,
      );
      String? focused() => FocusManager.instance.primaryFocus?.debugLabel;
      Future<void> escape() async {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
      }

      final drag = await tester.startGesture(
        at(tester, 0, 0.1),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveTo(at(tester, 0, 2.9));
      await drag.up();
      await tester.pump(const Duration(milliseconds: 500));
      await rightAt(tester, at(tester, 0, 4.5));
      expect(find.text('Show in Finder'), findsOneWidget);
      await escape();
      expect(find.text('Show in Finder'), findsNothing);
      expect(mdGridUnder(tester, grid).selection, isNotNull, reason: 'kept');
      expect(focused(), 'markdown grid');
      // With no menu, Escape is the page's, as before.
      await escape();
      expect(mdGridUnder(tester, grid).selection, isNull);

      // The several files a Command-click found.
      await cmdTap(tester, at(tester, 0, 12.5));
      await tester.pumpAndSettle();
      expect(find.text('lib/md_view.dart'), findsOneWidget);
      await escape();
      expect(find.text('lib/md_view.dart'), findsNothing);
      expect(focused(), 'markdown grid');

      // And those the right button found.
      await rightAt(tester, at(tester, 0, 12.5));
      expect(find.text('test/md_view.dart'), findsOneWidget);
      await escape();
      expect(find.text('test/md_view.dart'), findsNothing);
      expect(focused(), 'markdown grid');
      expect(tabbed, isEmpty);
      expect(opened, isEmpty);
    }, variant: macOS);

    // The review of task 310, round 1, finding 1: a name the project's
    // search finds nothing for left no menu, and the selection's items
    // with it.
    testWidgets("a name nothing is found for, the selection's menu", (
      tester,
    ) async {
      findsInProject();
      await showFile(tester, 'see stale.md here\n', fileFolder: dir);
      final drag = await tester.startGesture(
        at(tester, 0, 0.1),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveTo(at(tester, 0, 2.9));
      await drag.up();
      await tester.pump(const Duration(milliseconds: 500));

      await rightAt(tester, at(tester, 0, 6.5));
      await tester.pumpAndSettle();

      expect(find.text('Copy Text'), findsOneWidget);
      expect(find.text('Show in Finder'), findsNothing);
    }, variant: macOS);

    // The right button's menu and the menu of files found stood where they
    // were while the page scrolled under them, over other words; a search
    // answered after a scroll offered its menu there all the same
    // (proposal 86/5 of task 86's review).
    testWidgets('a scroll closes a menu over the page, and a search answered '
        'after it offers none', (tester) async {
      Completer<void>? held;
      findsInProject(gate: () => held?.future);
      await showFile(
        tester,
        'see [b](docs/b.md) and md_view.dart one.md\n\n'
        '${[for (var i = 0; i < 60; i++) '- line $i'].join('\n')}\n',
        fileFolder: dir,
      );
      Future<void> scroll(double by) async {
        tester.binding.handlePointerEvent(
          PointerScrollEvent(
            position: tester.getCenter(grid),
            scrollDelta: Offset(0, by),
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));
      }

      await rightAt(tester, at(tester, 0, 4.5));
      expect(find.text('Show in Finder'), findsOneWidget);
      await scroll(60);
      expect(find.text('Show in Finder'), findsNothing);
      await scroll(-1000);

      await cmdTap(tester, at(tester, 0, 12.5));
      expect(find.text('lib/md_view.dart'), findsOneWidget);
      await scroll(60);
      expect(find.text('lib/md_view.dart'), findsNothing);
      await scroll(-1000);

      // A search answered after the page scrolled.
      for (final command in [false, true]) {
        held = Completer<void>();
        if (command) {
          await cmdTap(tester, at(tester, 0, 12.5));
        } else {
          await rightAt(tester, at(tester, 0, 12.5));
        }
        expect(find.text('lib/md_view.dart'), findsNothing, reason: 'asked');
        await scroll(60);
        held.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(
          find.text('lib/md_view.dart'),
          findsNothing,
          reason: command ? 'Command' : 'right',
        );
        expect(find.byType(MenuItemButton), findsNothing);
        await scroll(-1000);
      }

      // A Command-click's one file found opens all the same: no menu stands
      // anywhere for it.
      held = Completer<void>();
      await cmdTap(tester, at(tester, 0, 24.5));
      await scroll(60);
      held.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(tabbed, ['$dir/docs/one.md']);
      expect(opened, isEmpty);
    }, variant: macOS);

    // A wide table slid sideways under the right button's menu, by a wheel
    // or a trackpad, and the menu stood over other words (the fourth review
    // of task 86, finding 2); a slide that moves nothing leaves it.
    testWidgets('a wide table slid sideways closes a menu over the page', (
      tester,
    ) async {
      findsInProject();
      final header = [for (var i = 0; i < 30; i++) 'c$i'];
      await showFile(
        tester,
        'see [b](docs/b.md) here\n\n| ${header.join(' | ')} |\n'
        '|${List.filled(30, '---').join('|')}|\n',
        fileFolder: dir,
      );
      final render = mdGridUnder(tester, grid);
      expect(render.mdLayout!.sideways(1), isTrue);
      // Clear of the menu, which stands over the table's left.
      final table = at(tester, 3, 35);
      final wheel = TestPointer(1, PointerDeviceKind.mouse);
      Future<void> turn(double by) async {
        await tester.sendEventToBinding(wheel.hover(table));
        await tester.sendEventToBinding(wheel.scroll(Offset(by, 0)));
        await tester.pump(const Duration(milliseconds: 500));
      }

      final menu = find.text('Show in Finder');
      await rightAt(tester, at(tester, 0, 4.5));
      expect(menu, findsOneWidget);
      // At its left end already: nothing slides.
      await turn(-60);
      expect(render.sidewaysOf(1), 0);
      expect(menu, findsOneWidget, reason: 'nothing slid');
      await turn(60);
      expect(render.sidewaysOf(1), 60);
      expect(menu, findsNothing, reason: 'a wheel');

      await rightAt(tester, at(tester, 0, 4.5));
      expect(menu, findsOneWidget);
      final pad = TestPointer(2, PointerDeviceKind.trackpad);
      await tester.sendEventToBinding(pad.panZoomStart(table));
      await tester.sendEventToBinding(
        pad.panZoomUpdate(table, pan: const Offset(-60, 0)),
      );
      await tester.sendEventToBinding(pad.panZoomEnd());
      await tester.pump(const Duration(milliseconds: 500));
      expect(render.sidewaysOf(1), 120);
      expect(menu, findsNothing, reason: 'a trackpad');
      expect(tabbed, isEmpty);
      expect(opened, isEmpty);
    }, variant: macOS);

    // ⌘F again on the match in sight, or an entry brought into sight where
    // it stood already, closed the menus over the page and took a search
    // under way for one the page had left, though nothing moved (the fourth
    // review of task 86, finding 3).
    testWidgets('what is brought into sight where it stands closes no menu, '
        'and a search under way still offers its own', (tester) async {
      Completer<void>? held;
      findsInProject(gate: () => held?.future);
      // Under the find bar, which stands over the top lines.
      final text =
          '${[for (var i = 0; i < 6; i++) '- line $i'].join('\n')}\n\n'
          'see [b](docs/b.md) and md_view.dart one.md\n\n'
          '${[for (var i = 6; i < 60; i++) '- line $i'].join('\n')}\n';
      await showFile(tester, text, fileFolder: dir, findable: true);
      final layout = mdGridUnder(tester, grid).mdLayout!;
      final see = [
        for (var i = 0; i < layout.lineCount; i++) layout.line(i).text,
      ].indexWhere((line) => line.startsWith('see'));
      // Read off the text, which the find bar open stands over.
      Offset onSee(double column) {
        final render = mdGridUnder(tester, grid);
        final cell = render.cellSize;
        return render.localToGlobal(
          Offset(render.left + column * cell.width, (see + 0.5) * cell.height),
        );
      }

      final view = tester.state<MdGridViewState>(grid);
      final vertical = tester
          .state<ScrollableState>(
            find.descendant(of: grid, matching: find.byType(Scrollable)),
          )
          .position;
      MdRange words(String these) {
        final start = text.indexOf(these);
        return (start: start, end: start + these.length);
      }

      final menu = find.text('Show in Finder');
      // The layout brings it into sight, and the frame after it closes a
      // menu where the page moved.
      Future<void> twoFrames() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
      }

      // ⌘F again over the match the bar shows, in sight, as Command-F in
      // the console asks of History's page.
      view.openFind();
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('markdown-find-field')),
        'line 3',
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(vertical.pixels, 0);
      await rightAt(tester, onSee(4.5));
      expect(menu, findsOneWidget);
      view.openFind();
      await twoFrames();
      expect(vertical.pixels, 0);
      expect(menu, findsOneWidget, reason: '⌘F');

      // An entry brought into sight where it stands.
      view.bring(words('line 4'));
      await twoFrames();
      expect(vertical.pixels, 0);
      expect(menu, findsOneWidget, reason: 'bring');

      // A search under way, answered after it; the menu first let go by a
      // press under it, as it stands over the name.
      await tester.tapAt(
        onSee(30) + Offset(0, mdGridUnder(tester, grid).cellSize.height),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(menu, findsNothing);
      held = Completer<void>();
      await rightAt(tester, onSee(12.5));
      expect(find.text('lib/md_view.dart'), findsNothing, reason: 'asked');
      view.bring(words('line 4'));
      await twoFrames();
      held.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('lib/md_view.dart'), findsOneWidget);

      // One out of sight moves the page, and the menu goes.
      view.bring(words('line 59'));
      await twoFrames();
      expect(vertical.pixels, greaterThan(0));
      expect(find.text('lib/md_view.dart'), findsNothing, reason: 'moved');
      expect(tabbed, isEmpty);
      expect(opened, isEmpty);
    }, variant: macOS);

    testWidgets('Cmd-click on a link in a header cell opens it', (
      tester,
    ) async {
      File('$dir/b.md').writeAsStringSync('');
      await showFile(
        tester,
        '| [x](b.md) | g |\n|---|---|\n| y | z |\n',
        fileFolder: dir,
      );
      await cmdTap(tester, at(tester, 1, 2.5));
      expect(tabbed, ['$dir/b.md']);
      expect(mdGridUnder(tester, grid).cells, isEmpty);
    }, variant: macOS);
  });

  // A task's feed: an entry's pictures stand in its frame's room, lines
  // that draw no source. A new entry coming while a picture is at the top
  // kept the words under it there instead, the picture jumping away.
  testWidgets("a new text keeps a frame's room at the top where it was", (
    tester,
  ) async {
    final entries = [for (var i = 0; i < 30; i++) 'entry $i'];
    List<MdFrame> framesOf(List<String> entries) {
      final frames = <MdFrame>[];
      var at = 0;
      for (final entry in entries) {
        frames.add(MdFrame(start: at, mark: '⏺', aside: '10:00', room: 6));
        at += entry.length + 2;
      }
      return frames;
    }

    await show(tester, entries.join('\n\n'), frames: framesOf(entries));
    final render = mdGridUnder(tester, grid);
    final line = render.cellSize.height;
    final words = render.mdLayout!.lineNear(framesOf(entries)[15].start);
    final position = scrolled(tester);
    // The third line of entry 15's room at the top.
    position.jumpTo((words - 4) * line);
    await tester.pump();
    expect(render.mdLayout!.complete, isTrue);
    final top = position.pixels;

    final more = [...entries, 'entry new'];
    await show(tester, more.join('\n\n'), frames: framesOf(more));
    expect(render.mdLayout!.complete, isTrue);
    expect(position.pixels, top);
  });

  // The owner's TODO.md, 2026-11-15: «последнее время стало очень долго
  // происходить переключение на другую сессию».
  testWidgets('a long text shows its end at once and fills in above it, '
      'what is in sight staying', (tester) async {
    final entries = [for (var i = 0; i < 300; i++) 'entry $i ${'word ' * 20}'];
    final frames = <MdFrame>[];
    var at = 0;
    for (final entry in entries) {
      frames.add(MdFrame(start: at, mark: '⏺', aside: '10:00'));
      at += entry.length + 2;
    }
    await show(tester, entries.join('\n\n'), frames: frames);
    final render = mdGridUnder(tester, grid);
    final layout = render.mdLayout!;
    expect(layout.complete, isFalse);
    final counted = layout.lineCount;
    final position = scrolled(tester);
    // At the top before the start is counted: a later entry is there, not
    // the text's start.
    position.jumpTo(0);
    expect(render.topSource, isNot(0));
    expect(render.topSource, layout.sourceAtLine(0));
    tester.state<MdGridViewState>(grid).toEnd();
    await tester.pump();
    expect(position.pixels, position.maxScrollExtent);
    final bottom = render.drawn.last;

    // Some frames counted, between frames: the end stays at the end.
    await tester.pump(Duration.zero);
    await tester.pump();
    expect(layout.lineCount, greaterThan(counted));
    expect(position.pixels, position.maxScrollExtent);
    expect(render.drawn.last, bottom);

    // Away from the end, what is at the top stays there.
    position.jumpTo(position.maxScrollExtent - 600);
    await tester.pump();
    final top = render.drawn.first;
    final source = render.topSource;
    for (var i = 0; i < 2000 && !layout.complete; i++) {
      await tester.pump(Duration.zero);
    }
    await tester.pump();
    expect(layout.complete, isTrue);
    expect(render.drawn.first, top);
    expect(render.topSource, source);
  });

  // The owner's task 95: «прокрутка md может резко остановиться посреди»,
  // «машина при этом нагружена. но это не должно влиять». A fling on a
  // Mac's trackpad goes up to 64 000 points a second.
  const flings = [(48000.0, 150), (16000.0, 500), (4000.0, 150)];

  /// The speed of a fling on a trackpad at [speed], a frame [late] after a
  /// new text came ([fresh]) or the same text again; 0 when it stopped.
  /// Each text its own: laid-out texts are kept between cases.
  Future<double> flungUp(
    WidgetTester tester,
    double speed,
    int late, {
    required bool fresh,
  }) async {
    List<MdFrame> framesOf(List<String> entries) {
      final frames = <MdFrame>[];
      var at = 0;
      for (final entry in entries) {
        frames.add(MdFrame(start: at, mark: '⏺', aside: '10:00'));
        at += entry.length + 2;
      }
      return frames;
    }

    Future<void> say(List<String> entries) => show(
      tester,
      entries.join('\n\n'),
      frames: framesOf(entries),
      followEnd: true,
      endHolds: true,
    );

    final tag = '$speed $late $fresh';
    final entries = [
      for (var i = 0; i < 1500; i++) 'turn $i ${'word ' * 20}$tag',
    ];
    await say(entries);
    final render = mdGridUnder(tester, grid);
    render.mdLayout!.firstLineOf(0);
    await tester.pump(Duration.zero);
    final position = scrolled(tester);
    position.jumpTo(position.maxScrollExtent / 2);
    await tester.pump();
    await tester.trackpadFling(grid, const Offset(0, 480), speed);
    await tester.pump(const Duration(milliseconds: 16));
    expect(position.activity!.velocity, lessThan(-speed / 2));

    // A new entry: laid out anew, counted from the end and up to the line
    // at the top. Then a frame of a loaded machine.
    await say(fresh ? [...entries, 'turn new'] : entries);
    expect(render.mdLayout!.complete, !fresh);
    await tester.pump(Duration(milliseconds: late));
    final activity = position.activity;
    final velocity = activity is BallisticScrollActivity
        ? activity.velocity
        : 0.0;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    return velocity;
  }

  /// As [flungUp], down a file in the source look that grew ([fresh]).
  Future<double> flungDown(
    WidgetTester tester,
    double speed,
    int late, {
    required bool fresh,
  }) async {
    final tag = '$speed $late $fresh';
    final lines = [
      for (var i = 0; i < 20000; i++) 'line $i ${'word ' * 8}$tag',
    ];
    Future<void> open(List<String> lines) =>
        show(tester, lines.join('\n'), look: MdLook.source, plain: true);
    await open(lines);
    final render = mdGridUnder(tester, grid);
    for (var i = 0; i < 2000 && !render.mdLayout!.complete; i++) {
      await tester.pump(Duration.zero);
    }
    final position = scrolled(tester);
    position.jumpTo(position.maxScrollExtent / 2);
    await tester.pump();
    await tester.trackpadFling(grid, const Offset(0, -480), speed);
    await tester.pump(const Duration(milliseconds: 16));
    expect(position.activity!.velocity, greaterThan(speed / 2));

    // The file grew: laid out anew, counted from its start and down to the
    // line at the top. Then a frame of a loaded machine.
    await open(fresh ? [...lines, 'line new'] : lines);
    expect(render.mdLayout!.complete, !fresh);
    await tester.pump(Duration(milliseconds: late));
    final activity = position.activity;
    final velocity = activity is BallisticScrollActivity
        ? activity.velocity
        : 0.0;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    return velocity;
  }

  for (final (speed, late) in flings) {
    testWidgets('a fling up at $speed keeps its speed when a new text comes '
        'and a frame is ${late}ms late: it does not run into the lines not '
        'counted yet', (tester) async {
      final free = await flungUp(tester, speed, late, fresh: false);
      final fling = await flungUp(tester, speed, late, fresh: true);
      expect(free, lessThan(0));
      expect(fling, closeTo(free, free.abs() * 0.05));
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('a fling down a file at $speed keeps its speed when the file '
        'changes and a frame is ${late}ms late: it does not run into the '
        'lines not counted yet', (tester) async {
      final free = await flungDown(tester, speed, late, fresh: false);
      final fling = await flungDown(tester, speed, late, fresh: true);
      expect(free, greaterThan(0));
      expect(fling, closeTo(free, free * 0.05));
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  }

  // A fling counts its way ahead only where the lines wait, and none once
  // a finger catches it: the frame would wait on lines it never reaches.
  group('the way of a fling counted ahead', () {
    List<MdFrame> framesOf(List<String> entries) {
      final frames = <MdFrame>[];
      var at = 0;
      for (final entry in entries) {
        frames.add(MdFrame(start: at, mark: '⏺', aside: '10:00'));
        at += entry.length + 2;
      }
      return frames;
    }

    Future<void> say(WidgetTester tester, List<String> entries) => show(
      tester,
      entries.join('\n\n'),
      frames: framesOf(entries),
      followEnd: true,
      endHolds: true,
    );

    /// The lines the reserve at rest counts at most: its way, and an entry
    /// counted whole at its edge.
    int atRest(RenderMdGrid render) =>
        (kMaxFlingVelocity / 2 / render.cellSize.height).ceil() + 10;

    testWidgets('is not counted on the other side when the fling goes to an '
        'end counted already', (tester) async {
      final entries = [
        for (var i = 0; i < 1500; i++) 'turn $i ${'word ' * 20}to the end',
      ];
      await say(tester, entries);
      final render = mdGridUnder(tester, grid);
      expect(render.mdLayout!.complete, isFalse);
      final position = scrolled(tester);
      expect(position.pixels, position.maxScrollExtent);
      // Down to the end the view is at, as fast as a trackpad goes.
      await tester.trackpadFling(grid, const Offset(0, -480), 48000);
      expect(position.activity, isA<BallisticScrollActivity>());
      await say(tester, [...entries, 'turn new']);
      expect(render.mdLayout!.complete, isFalse);
      expect(render.countedAhead, lessThanOrEqualTo(atRest(render)));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('is not counted once a finger catches the fling and drags '
        'on', (tester) async {
      final entries = [
        for (var i = 0; i < 1500; i++) 'turn $i ${'word ' * 20}caught',
      ];
      await say(tester, entries);
      final render = mdGridUnder(tester, grid);
      final position = scrolled(tester);
      position.jumpTo(position.maxScrollExtent / 2);
      await tester.pump();
      await tester.trackpadFling(grid, const Offset(0, 480), 48000);
      await tester.pump(const Duration(milliseconds: 16));
      expect(position.activity, isA<BallisticScrollActivity>());
      // Caught, and dragged on up.
      final finger = await tester.startGesture(tester.getCenter(grid));
      await finger.moveBy(const Offset(0, 40));
      await tester.pump();
      await finger.moveBy(const Offset(0, 40));
      await tester.pump();
      expect(position.activity, isA<DragScrollActivity>());
      await say(tester, [...entries, 'turn new']);
      expect(render.mdLayout!.complete, isFalse);
      expect(render.countedAhead, lessThanOrEqualTo(atRest(render)));
      await finger.up();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  });

  // The owner's task 55, 2026-12-01: «который раз вижу, что беседа
  // оказалась где-то далеко от того места, где я был».
  testWidgets('a new text right after frames counted above keeps what is at '
      'the top', (tester) async {
    List<MdFrame> framesOf(List<String> entries) {
      final frames = <MdFrame>[];
      var at = 0;
      for (final entry in entries) {
        frames.add(MdFrame(start: at, mark: '⏺', aside: '10:00'));
        at += entry.length + 2;
      }
      return frames;
    }

    Future<void> say(List<String> entries, {Duration? after}) => show(
      tester,
      entries.join('\n\n'),
      frames: framesOf(entries),
      followEnd: true,
      endHolds: true,
      after: after,
    );

    var entries = [for (var i = 0; i < 300; i++) 'turn $i ${'word ' * 20}'];
    await say(entries);
    final render = mdGridUnder(tester, grid);
    for (var i = 0; i < 2000 && !render.mdLayout!.complete; i++) {
      await tester.pump(Duration.zero);
    }
    await tester.pump();
    final position = scrolled(tester);
    // Entry 150 at the top, half way up.
    final middle = render.mdLayout!.lineNear(framesOf(entries)[150].start);
    position.jumpTo(middle * render.cellSize.height);
    await tester.pump();
    final top = render.drawn.first;
    expect(top, startsWith('⏺ turn 150 '));
    final source = render.topSource;

    // A new entry: laid out anew from the end, the frames above waiting.
    entries = [...entries, 'turn new'];
    await say(entries);
    expect(render.mdLayout!.complete, isFalse);
    expect(render.drawn.first, top);

    // Some of them counted between frames, and another entry in the next
    // frame, before its layout.
    entries = [...entries, 'turn newer'];
    await say(entries, after: Duration.zero);
    expect(render.drawn.first, top);
    expect(render.topSource, source);

    // The rest counted: what is at the top stays there.
    for (var i = 0; i < 2000 && !render.mdLayout!.complete; i++) {
      await tester.pump(Duration.zero);
    }
    await tester.pump();
    expect(render.mdLayout!.complete, isTrue);
    expect(render.drawn.first, top);
  });

  // The same lines counted above between layouts, for a node asked for:
  // History's map and its lit entries read where entries stand, a press
  // reads the entry under it, and the map scrolls the page to a place it
  // read.
  testWidgets('lines counted above for a node asked for: where the entries '
      'stand, the one pressed, and a scroll to one, are in the lines there '
      'are now', (tester) async {
    List<MdFrame> framesOf(List<String> entries) {
      final frames = <MdFrame>[];
      var at = 0;
      for (final entry in entries) {
        frames.add(MdFrame(start: at, mark: '⏺', aside: '10:00'));
        at += entry.length + 2;
      }
      return frames;
    }

    int? told;
    Future<void> say(List<String> entries) => show(
      tester,
      entries.join('\n\n'),
      frames: framesOf(entries),
      followEnd: true,
      onPlace: (place) => told = place,
    );
    var entries = [for (var i = 0; i < 300; i++) 'item $i ${'word ' * 20}'];
    final frames = framesOf(entries);
    await say(entries);
    final render = mdGridUnder(tester, grid);
    final layout = render.mdLayout!;
    expect(layout.complete, isFalse);
    final view = tester.state<MdGridViewState>(grid);
    final last = frames.last.start;
    final before = view.linesBetween(last, null)!.top;
    final source = render.topSource;
    final under = render.localToGlobal(
      Offset(40, render.cellSize.height * 1.5),
    );
    final pressed = view.sourceAt(under);
    expect(pressed, isNotNull);

    // Counted to the first node between frames, as a press there asks.
    final above = layout.linesAbove;
    layout.firstLineOf(0);
    expect(layout.complete, isTrue);
    expect(layout.linesAbove, greaterThan(above));
    expect(view.linesBetween(last, null)!.top, before);
    expect(render.topSource, source);
    expect(view.sourceAt(under), pressed);
    // The count asks for a layout; the frame comes after it.
    await tester.pump(Duration.zero);
    expect(render.topSource, source);
    expect(view.linesBetween(last, null)!.top, before);
    expect(view.sourceAt(under), pressed);

    // A new entry, laid out anew; a place read in the lines counted for it
    // is scrolled to before the layout comes, and told once it is there.
    entries = [...entries, 'item new'];
    await say(entries);
    var fresh = render.mdLayout!;
    expect(fresh.complete, isFalse);
    expect(fresh.countedAt(frames[100].start), isFalse);
    final line = render.cellSize.height;
    view.scrollTo(fresh.placeOf(frames[100].start)!.line * line);
    await tester.pump();
    expect(render.drawn.first, startsWith('⏺ item 100 '));
    expect(told, render.topSource);
    for (var i = 0; i < 2000 && !render.mdLayout!.complete; i++) {
      await tester.pump(Duration.zero);
    }
    await tester.pump();
    expect(render.drawn.first, startsWith('⏺ item 100 '));

    // A scroll there, and a new entry in the same frame: the entry
    // scrolled to is what the new text keeps at the top.
    entries = [...entries, 'item newer'];
    await say(entries);
    fresh = render.mdLayout!;
    expect(fresh.countedAt(frames[10].start), isFalse);
    view.scrollTo(fresh.placeOf(frames[10].start)!.line * line);
    expect(told, fresh.sourceAtLine(fresh.lineNear(frames[10].start)));
    entries = [...entries, 'item newest'];
    await say(entries);
    expect(render.drawn.first, startsWith('⏺ item 10 '));
    for (var i = 0; i < 2000 && !render.mdLayout!.complete; i++) {
      await tester.pump(Duration.zero);
    }
    // The count asked between frames, left after the layout counted the
    // rest ahead of the lines in sight.
    await tester.pump(Duration.zero);
    expect(render.drawn.first, startsWith('⏺ item 10 '));
  });

  // Home as the lines above are counted: the text's top as it is counted
  // now, as a scroll to 0 goes, not the first line counted before.
  testWidgets('home as lines are counted above goes to the top there is now', (
    tester,
  ) async {
    final entries = [for (var i = 0; i < 300; i++) 'step $i ${'word ' * 20}'];
    final frames = <MdFrame>[];
    var at = 0;
    for (final entry in entries) {
      frames.add(MdFrame(start: at, mark: '⏺', aside: '10:00'));
      at += entry.length + 2;
    }
    await show(tester, entries.join('\n\n'), frames: frames, followEnd: true);
    final render = mdGridUnder(tester, grid);
    final layout = render.mdLayout!;
    expect(layout.complete, isFalse);
    await tester.tap(grid);
    await tester.pump();
    layout.firstLineOf(0);
    expect(layout.complete, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pump();
    expect(render.drawn.first, startsWith('⏺ step 0 '));
    // The press's own timers.
    await tester.pumpAndSettle();
  });

  // The History drawer's page held by its bottom, sized in the frame lines
  // were counted above in: the bottom held, the lines counted kept too.
  testWidgets('a view held by its bottom sized as lines are counted above '
      'keeps the line at the bottom', (tester) async {
    final entries = [for (var i = 0; i < 300; i++) 'note $i ${'word ' * 20}'];
    final frames = <MdFrame>[];
    var at = 0;
    for (final entry in entries) {
      frames.add(MdFrame(start: at, mark: '⏺', aside: '10:00'));
      at += entry.length + 2;
    }
    Future<void> sized(double height, {Duration? after}) => show(
      tester,
      entries.join('\n\n'),
      frames: frames,
      size: Size(600, height),
      followEnd: true,
      endHolds: true,
      after: after,
    );
    await sized(400);
    final render = mdGridUnder(tester, grid);
    expect(render.mdLayout!.complete, isFalse);
    // Scrolled up a little, in the lines counted first.
    final position = scrolled(tester);
    position.jumpTo(position.pixels - 10 * render.cellSize.height);
    await tester.pump();
    final bottom = render.drawn.last;
    final source = render.bottomSource;

    await sized(250, after: Duration.zero);
    expect(render.drawn.last, bottom);
    expect(render.bottomSource, source);
    for (var i = 0; i < 2000 && !render.mdLayout!.complete; i++) {
      await tester.pump(Duration.zero);
    }
    await tester.pump();
    expect(render.drawn.last, bottom);
  });

  // The owner, 2026-11-30: «делай сразу и досчёт кусками»; a log of 20 MB
  // held the window 3 s counting its every line.
  testWidgets('a long file shows its start at once and fills in below it, '
      'what is in sight staying', (tester) async {
    final lines = [for (var i = 0; i < 20000; i++) 'line $i ${'word ' * 30}'];
    await show(
      tester,
      '${lines.join('\n')}\n',
      look: MdLook.source,
      plain: true,
    );
    final render = mdGridUnder(tester, grid);
    final layout = render.mdLayout!;
    expect(layout.complete, isFalse);
    final position = scrolled(tester);
    expect(position.pixels, 0);
    final first = render.drawn.first;
    final counted = layout.lineCount;
    final extent = position.maxScrollExtent;

    // Some lines counted, between frames: below, the start stays.
    await tester.pump(Duration.zero);
    await tester.pump();
    expect(layout.lineCount, greaterThan(counted));
    expect(position.maxScrollExtent, greaterThan(extent));
    expect(position.pixels, 0);
    expect(render.drawn.first, first);

    // Down the file, what is at the top stays there.
    position.jumpTo(position.maxScrollExtent / 2);
    await tester.pump();
    final pixels = position.pixels;
    final top = render.drawn.first;
    final source = render.topSource;
    for (var i = 0; i < 2000 && !layout.complete; i++) {
      await tester.pump(Duration.zero);
    }
    await tester.pump();
    expect(layout.complete, isTrue);
    expect(layout.lineCount, greaterThan(20000));
    expect(position.pixels, pixels);
    expect(render.drawn.first, top);
    expect(render.topSource, source);
  });

  // Task 302: a markdown file's Text look was counted whole before its first
  // lines showed, `docs/architecture.md` 1.4 s on a debug build; now both
  // looks count down from the start, and what asks for a place below the
  // lines counted counts down to it.
  group('a long markdown file counted from its start', () {
    final macOS = TargetPlatformVariant.only(TargetPlatform.macOS);
    // Each case its own text: a layout kept for a text is the next case's.
    String long(String tag) => '$tag\n\n${paragraphs(2000, 'line')}';
    const small = Size(600, 300);

    /// The grid gone, its count between frames left with nothing to count.
    Future<void> gone(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(Duration.zero);
    }

    testWidgets("a long file's text shows its start at once and fills in "
        'below it', (tester) async {
      await show(tester, long('start'), size: small);
      final render = mdGridUnder(tester, grid);
      final layout = render.mdLayout!;
      expect(layout.complete, isFalse);
      expect(layout.countsDown, isTrue);
      expect(render.drawn.first, 'start');
      for (var i = 0; i < 5000 && !layout.complete; i++) {
        await tester.pump(Duration.zero);
      }
      await tester.pump();
      expect(layout.complete, isTrue);
      expect(layout.lineCount, 4001);
      expect(render.drawn.first, 'start');
    });

    for (final look in MdLook.values) {
      testWidgets('Cmd-click on #anchor below the lines counted scrolls to '
          'its heading, $look', (tester) async {
        await show(
          tester,
          '${long('[go](#far-away)')}\n\n# Far away\n\nafter',
          size: small,
          look: look,
        );
        final layout = mdGridUnder(tester, grid).mdLayout!;
        expect(layout.complete, isFalse);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.tapAt(at(tester, 0, 1.5), kind: PointerDeviceKind.mouse);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pump();
        // At the top, or as near as the end lets it.
        expect(
          mdGridDrawn(tester, grid),
          contains(look == MdLook.text ? 'Far away' : '# Far away'),
        );
        await gone(tester);
      }, variant: macOS);

      testWidgets('Cmd-A, Cmd-C before the count ends copies the whole file, '
          '$look', (tester) async {
        catchCopies(tester);
        final text = long('copy $look');
        await show(tester, text, size: small, look: look);
        final layout = mdGridUnder(tester, grid).mdLayout!;
        expect(layout.complete, isFalse);
        await chord(tester, LogicalKeyboardKey.keyA);
        await chord(tester, LogicalKeyboardKey.keyC);
        expect(copied, text);
        await gone(tester);
      }, variant: macOS);

      testWidgets('End before the count ends goes to the end, $look', (
        tester,
      ) async {
        await show(tester, long('end $look'), size: small, look: look);
        final layout = mdGridUnder(tester, grid).mdLayout!;
        expect(layout.complete, isFalse);
        await tester.tap(grid);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.end);
        await tester.pump();
        expect(mdGridDrawn(tester, grid).last, 'line 1999');
        await gone(tester);
      }, variant: macOS);
    }

    // The review of task 302's design: a conversation has its end, and End
    // counting it all would count its older frames too, the count of a long
    // conversation #55 and #95 took away.
    testWidgets('End in framed Text keeps older frames lazy', (tester) async {
      final text = long('framed');
      final frames = <MdFrame>[const MdFrame(start: 0, mark: '⏺')];
      var start = 'framed'.length + 2;
      for (var i = 0; i < 2000; i++) {
        frames.add(MdFrame(start: start, mark: '⏺'));
        start += 'line $i'.length + 2;
      }
      await show(tester, text, size: small, frames: frames, followEnd: true);
      final layout = mdGridUnder(tester, grid).mdLayout!;
      expect(layout.complete, isFalse);
      expect(layout.countsDown, isFalse);
      await tester.tap(grid);
      await tester.pump();
      scrolled(tester).jumpTo(0);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.end);
      await tester.pump();
      expect(layout.complete, isFalse);
      expect(mdGridDrawn(tester, grid).last, contains('line 1999'));
      await gone(tester);
    }, variant: macOS);
  });
}

final class _Opener implements LinkOpener {
  _Opener([this.opened, this.selected]);

  final List<Uri>? opened;
  final List<String>? selected;

  @override
  Future<bool> open(Uri target) async {
    opened?.add(target);
    return true;
  }

  @override
  Future<bool> select(String path) async {
    selected?.add(path);
    return true;
  }
}

final class _Editor implements ConsoleFileEditor {
  final edited = <String>[];
  final asked = <String>[];

  @override
  Future<bool> takes(String path) async => true;

  @override
  Future<void> edit(String path, {int? line, int? column}) async =>
      edited.add(path);

  @override
  Future<bool?> askOutside(String path) async {
    asked.add(path);
    return null;
  }
}

int red(int pixel) => pixel >> 24 & 0xFF;
int green(int pixel) => pixel >> 16 & 0xFF;

/// The colour of the grid's first [rows] lines, in the middle of each,
/// at the cells [at]: the cell 2 is in the column of the numbers.
Future<List<List<int>>> groundsOf(
  WidgetTester tester, {
  required int rows,
  required List<int> at,
}) async {
  final grid = find.byType(MdGridView);
  final cell = mdGridUnder(tester, grid).cellSize;
  final origin = tester.getTopLeft(grid);
  final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
  final bounds = Offset.zero & tester.view.physicalSize;
  final pixels = (await tester.runAsync(() async {
    final image = await layer.toImage(bounds);
    final data = await image.toByteData();
    image.dispose();
    return data;
  }))!;
  final width = bounds.width.toInt();
  return [
    for (var row = 0; row < rows; row++)
      [
        for (final column in at)
          pixels.getUint32(
            ((origin.dy + (row + 0.5) * cell.height).toInt() * width +
                    (origin.dx + (column + 0.5) * cell.width).toInt()) *
                4,
          ),
      ],
  ];
}
