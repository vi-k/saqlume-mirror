import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/highlight/code_tones.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/markdown/md_ansi.dart';
import 'package:saqlume/markdown/md_doc.dart';
import 'package:saqlume/markdown/md_grid_view.dart';
import 'package:saqlume/markdown/md_inline.dart';
import 'package:saqlume/markdown/md_layout.dart';
import 'package:saqlume/markdown/md_view.dart';
import 'package:saqlume/project/watched_file.dart';

import '../support/real_io.dart';
import 'md_grid_helpers.dart';

void main() {
  late Directory room;
  late String dir;
  late String path;
  late List<String> tabbed;
  late List<Uri> opened;
  late ConsoleLinks links;
  late WatchedFiles files;
  final grid = find.byType(MdGridView);

  setUp(() {
    room = Directory.systemTemp.createTempSync('saqlume-md-view');
    dir = room.path;
    path = '$dir/a.md';
    tabbed = [];
    opened = [];
    links =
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
    files = WatchedFiles();
    addTearDown(files.dispose);
  });

  tearDown(() => room.deleteSync(recursive: true));

  /// A case over the view of `a.md`.
  void viewTest(
    String description,
    Future<void> Function(WidgetTester) body, {
    TestVariant<Object?> variant = const DefaultTestVariant(),
  }) {
    testWidgets(description, variant: variant, (tester) async {
      await body(tester);
    });
  }

  /// The view of `a.md` holding [text], in a window of [size], once read.
  Future<WatchedFile> show(
    WidgetTester tester,
    String text, {
    Size size = const Size(600, 400),
    String? folder,
    MdLook look = MdLook.source,
    ({int? line, String? anchor, int number})? jump,
    int? place,
    ValueChanged<int>? onPlace,
    bool plain = false,
    String? language,
    String? base,
    Future<Uint8List?> Function(String code, String language)? tonesOf,
  }) async {
    File(path).writeAsStringSync(text);
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final document = files.hold(path);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: localizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Material(
          child: MarkdownView(
            path: path,
            document: document,
            links: links,
            folder: folder,
            look: look,
            jump: jump,
            place: place,
            onPlace: onPlace == null ? null : (place, _) => onPlace(place),
            plain: plain || language != null,
            language: language,
            base: base,
            tonesOf: tonesOf ?? codeTonesAway,
          ),
        ),
      ),
    );
    await settleIo(tester, () => document.state == WatchedFileState.ready);
    await tester.pump();
    return document;
  }

  List<String> drawn(WidgetTester tester) => mdGridDrawn(tester, grid);

  /// The middle of [column] of the drawn [line], past the line numbers'
  /// column.
  Offset at(WidgetTester tester, int line, double column) {
    final render = mdGridUnder(tester, grid);
    final cell = render.cellSize;
    return tester.getTopLeft(grid) +
        Offset(render.left + column * cell.width, (line + 0.5) * cell.height);
  }

  Future<void> cmdTap(WidgetTester tester, Offset where) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.tapAt(where, kind: PointerDeviceKind.mouse);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump(const Duration(milliseconds: 500));
  }

  final macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

  group('changes', () {
    /// The view of `a.md` again, its [document] the same, in [look]
    /// against [base].
    Future<void> again(
      WidgetTester tester,
      WatchedFile document, {
      required MdLook look,
      String? base,
      ValueChanged<int>? onPlace,
      ({int? line, String? anchor, int number})? jump,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Material(
            child: MarkdownView(
              path: path,
              document: document,
              links: links,
              look: look,
              base: base,
              onPlace: onPlace == null ? null : (place, _) => onPlace(place),
              jump: jump,
              tonesOf: (_, _) async => null,
            ),
          ),
        ),
      );
      await tester.pump();
    }

    viewTest("a markdown file's lines as written, the removed ones among "
        'them, numbered as the file\'s', (tester) async {
      await show(
        tester,
        '# Title\n\n**new** words\n',
        look: MdLook.changes,
        base: '# Title\n\nold words\n',
        tonesOf: (_, _) async => null,
      );
      expect(drawn(tester), ['# Title', '', 'old words', '**new** words']);
      expect(mdGridUnder(tester, grid).numbers, ['1  ', '2  ', '  -', '3 +']);
    });

    viewTest("a markdown file's lines in the colours of its source, on "
        'either side', (tester) async {
      // The owner at the trial of task 452: «сразу с рацветкой, как в режиме
      // исходник». The changes had only the backticks of Prism's markdown.
      const text =
          '# Title\n\n**new** `code` [words](a.md)\n\n'
          '| a | b |\n| - | - |\n| *c* | d |\n\n```dart\nfinal a = 1;\n```\n';
      Map<String, List<int>> inks() {
        final view = tester.widget<MdGridView>(grid);
        final layout = MdLayout(
          view.plain
              ? MdDoc.plain(view.text, inks: view.inks)
              : MdDoc.parse(view.text),
          look: MdLook.source,
          columns: 200,
        );
        return {
          for (var i = 0; i < layout.lineCount; i++)
            if (layout.line(i) case final line when line.table == null)
              line.text: line.inks,
        };
      }

      final document = await show(tester, text, look: MdLook.source);
      final source = inks();
      await again(
        tester,
        document,
        look: MdLook.changes,
        base: '## Old\n${text.substring(8)}',
      );
      final changes = inks();
      for (final MapEntry(key: line, value: own) in source.entries) {
        expect(changes[line], own, reason: line);
      }
      expect(source, contains('final a = 1;'));
      expect(changes['## Old'], everyElement(MdInk.heading | MdInk.bold));
      expect(changes['| - | - |'], everyElement(MdInk.quiet));
      expect(changes['| *c* | d |']![3], MdInk.italic);
      expect(changes['| a | b |']![2], MdInk.bold);
    });

    // The owner at the trial of task 452: «у md файлов раскраски сейчас нет
    // вообще никакой». The stand had a short file alone.
    viewTest('a long markdown file, read away from the window, has its '
        'colours too', (tester) async {
      final text = '# Title\n\n${'some **bold** `code` words\n' * 2000}';
      final document = await show(tester, text);
      await again(
        tester,
        document,
        look: MdLook.changes,
        base: '${text}an old line\n',
      );
      for (var i = 0; i < 100; i++) {
        if (tester.widget<MdGridView>(grid).inks != null) break;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
      expect(tester.takeException(), isNull);
      final inks = tester.widget<MdGridView>(grid).inks!;
      expect(inks[2] & MdInk.heading, isNot(0));
    });

    // The owner at the trial of task 452: «для диффов нужен minimap, чтобы
    // сразу было видно, где изменения».
    group('the map', () {
      final map = find.byKey(const ValueKey('changes-map'));
      final lines = [for (var i = 1; i <= 4000; i++) 'line $i'];
      final base = '${lines.join('\n')}\n';
      final text =
          '${[for (final line in lines)
            if (line == 'line 10' || line == 'line 3990') '$line new' else line].join('\n')}\n';

      viewTest('has each change of a long file, and a press goes there', (
        tester,
      ) async {
        final document = await show(tester, text, plain: true);
        expect(map, findsNothing);
        await again(tester, document, look: MdLook.changes, base: base);
        for (var i = 0; i < 100 && map.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }
        // The lines are counted a part at a time.
        for (var i = 0; i < 100; i++) {
          await tester.pump(const Duration(milliseconds: 1));
        }
        final box = tester.getRect(map);
        final view = tester.getRect(find.byType(MarkdownView));
        expect(box.right, view.right);
        final painted = find.descendant(
          of: map,
          matching: find.byType(CustomPaint),
        );
        // Its ground, the four strokes, the window.
        expect(painted, paintsExactlyCountTimes(#drawRect, 6));
        expect(drawn(tester), isNot(contains('line 3990 new')));
        await tester.tapAt(Offset(box.center.dx, box.bottom - 2));
        await tester.pump();
        expect(drawn(tester), contains('line 3990 new'));
        await tester.tapAt(Offset(box.center.dx, box.top + 1));
        await tester.pump();
        expect(drawn(tester).first, 'line 1');
      });

      viewTest('of a short file has its changes beside their lines', (
        tester,
      ) async {
        final document = await show(tester, 'a\nc\n', plain: true);
        await again(tester, document, look: MdLook.changes, base: 'a\nb\n');
        final high = mdGridUnder(tester, grid).cellSize.height;
        final box = tester.getRect(map);
        final top = tester.getRect(grid).top - box.top;
        expect(
          find.descendant(of: map, matching: find.byType(CustomPaint)),
          paints
            ..rect()
            ..rect(rect: Rect.fromLTWH(0, top + high, 5.5, high))
            ..rect(rect: Rect.fromLTWH(6.5, top + 2 * high, 5.5, high)),
        );
      });

      viewTest('is not there with nothing changed', (tester) async {
        final document = await show(tester, 'a\nb\n', plain: true);
        await again(tester, document, look: MdLook.changes, base: 'a\nb\n');
        expect(tester.widget<MdGridView>(grid).diff, isNotNull);
        expect(map, findsNothing);
      });
    });

    viewTest('with no base, the source', (tester) async {
      await show(tester, '# Title\n\n**b**\n', look: MdLook.changes);
      expect(drawn(tester), ['# Title', '', '**b**']);
      expect(tester.widget<MdGridView>(grid).diff, isNull);
    });

    viewTest('a switch to the changes keeps the line at the top, lines '
        'removed above it', (tester) async {
      // The review of task 27's design, finding 10: kept at the same offset,
      // the top went to the lines removed above it.
      final lines = [for (var i = 1; i <= 80; i++) 'line $i'];
      final text = '${lines.join('\n')}\n';
      final base =
          '${[for (var i = 1; i <= 10; i++) 'gone $i', ...lines].join('\n')}\n';
      final told = <int>[];
      final document = await show(
        tester,
        text,
        place: text.indexOf('line 40\n'),
        onPlace: told.add,
        plain: true,
      );
      expect(drawn(tester).first, 'line 40');
      await again(
        tester,
        document,
        look: MdLook.changes,
        base: base,
        onPlace: told.add,
      );
      expect(drawn(tester).first, 'line 40');
      await again(tester, document, look: MdLook.source, onPlace: told.add);
      expect(drawn(tester).first, 'line 40');
    });

    viewTest("a markdown file's long lines wrap in the changes as in its "
        'source', (tester) async {
      // The review of task 27's code, finding 5: markdown's tones took the
      // lines for a code file's, run on sideways.
      final long = List.filled(40, 'word').join(' ');
      final text = '# Title\n\n$long\n';
      final document = await show(tester, text, size: const Size(300, 400));
      final source = drawn(tester).length;
      expect(source, greaterThan(4));
      await again(
        tester,
        document,
        look: MdLook.changes,
        base: '# Title\n\nold\n$long\n',
      );
      expect(drawn(tester), hasLength(source + 1));
    });

    viewTest('a base come after the first frame shows the lines removed at '
        "the file's head", (tester) async {
      // The review of task 27's code, finding 2: the top at the file's
      // start went to its first line, under the removed ones.
      final lines = [for (var i = 1; i <= 80; i++) 'line $i'];
      final text = '${lines.join('\n')}\n';
      final document = await show(
        tester,
        text,
        plain: true,
        look: MdLook.changes,
      );
      expect(drawn(tester).first, 'line 1');
      await again(
        tester,
        document,
        look: MdLook.changes,
        base: '# gone\n$text',
      );
      expect(drawn(tester).first, '# gone');
    });

    viewTest('the place told is in the file, a removed line at the top '
        "the file's line under it", (tester) async {
      final told = <int>[];
      const text = 'a\nb\nc\n';
      final document = await show(tester, text, plain: true);
      await again(
        tester,
        document,
        look: MdLook.changes,
        base: 'a\nx\nb\nc\n',
        onPlace: told.add,
      );
      final render = mdGridUnder(tester, grid);
      // Scrolled a line down: the removed `x` at the top.
      await tester.drag(grid, Offset(0, -render.cellSize.height));
      await tester.pump();
      expect(drawn(tester).first, 'x');
      expect(told.last, text.indexOf('b'));
    });

    viewTest('its edits are gone to one by one, those by the end too', (
      tester,
    ) async {
      // Lines 20, 60 and 78 of 80 changed: the last two come into the last
      // screen, where neither can stand at the top.
      final lines = [for (var i = 1; i <= 80; i++) 'line $i'];
      final base = '${lines.join('\n')}\n';
      for (final i in [20, 72, 78]) {
        lines[i - 1] = 'new $i';
      }
      final document = WatchedFile.fixed(path, '${lines.join('\n')}\n');
      final told = <(int, int)>[];
      final places = <int>[];
      Future<void> go(({int index, int number})? change) async {
        tester.view
          ..physicalSize = const Size(600, 400)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: localizationDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Material(
              child: MarkdownView(
                path: path,
                document: document,
                links: links,
                look: MdLook.changes,
                base: base,
                plain: true,
                change: change,
                onPlace: (place, _) => places.add(place),
                onChanges: (count, index) => told.add((count, index)),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(Duration.zero);
      }

      await go(null);
      expect(told.last, (3, -1));
      await go((index: 0, number: 1));
      expect(drawn(tester)[MarkdownView.changeLead], 'line 20');
      expect(told.last, (3, 0));
      await go((index: 1, number: 2));
      expect(drawn(tester), contains('new 72'));
      expect(told.last, (3, 1));
      await go((index: 2, number: 3));
      expect(drawn(tester), contains('new 78'));
      expect(told.last, (3, 2));
      await go((index: -1, number: 4));
      expect(told.last, (3, 2));

      // Scrolled by the owner, the top says which.
      await tester.drag(grid, const Offset(0, 3000));
      await tester.pump();
      await tester.pump();
      expect(told.last, (3, -1));
      expect(places.last, 0);
    });

    viewTest("a link's line is the file's line", (tester) async {
      final lines = [for (var i = 1; i <= 80; i++) 'line $i'];
      final text = '${lines.join('\n')}\n';
      final base = '${['gone', ...lines].join('\n')}\n';
      final document = await show(tester, text, plain: true);
      await again(
        tester,
        document,
        look: MdLook.changes,
        base: base,
        jump: (line: 30, anchor: null, number: 1),
      );
      expect(drawn(tester).first, 'line 30');
    });

    viewTest('the file written anew is drawn against the base again', (
      tester,
    ) async {
      final document = await show(
        tester,
        'a\nb\n',
        plain: true,
        look: MdLook.changes,
        base: 'a\nb\n',
      );
      expect(mdGridUnder(tester, grid).numbers, ['1  ', '2  ']);
      File(path).writeAsStringSync('a\nB\n');
      await settleIo(tester, () => document.text == 'a\nB\n');
      await tester.pump();
      expect(drawn(tester), ['a', 'b', 'B']);
      expect(mdGridUnder(tester, grid).numbers, ['1  ', '  -', '2 +']);
    });

    // Task 306: a file written over under a read is read again after a
    // pause on the fake clock, which the wait for the file work did not move:
    // the read held until the wait gave up, a minute later.
    viewTest('a file written over under its read is drawn anew', (
      tester,
    ) async {
      final document = await show(tester, 'a\n', plain: true);
      document.afterRead = () {
        document.afterRead = null;
        File(path).writeAsStringSync('x\ny\n');
      };
      File(path).writeAsStringSync('x\n');
      await settleIo(tester, () => document.text == 'x\ny\n');
      await tester.pump();
      expect(drawn(tester), ['x', 'y']);
    });
  });

  // TODO.md, the owner's, 2026-11-17: «мы умеем открывать ссылки с номерами
  // строк file.md:12 на нужной строке?».
  viewTest('a jump shows the line a link named at the top', (tester) async {
    final text = [for (var i = 1; i <= 60; i++) 'line $i'].join('\n');
    final places = <int>[];
    final document = await show(
      tester,
      text,
      jump: (line: 30, anchor: null, number: 1),
      onPlace: places.add,
    );
    expect(drawn(tester).first, 'line 30');
    expect(places.last, mdLineStart(text, 30));

    Future<void> again(({int? line, String? anchor, int number})? jump) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Material(
            child: MarkdownView(
              path: path,
              document: document,
              links: links,
              look: MdLook.source,
              jump: jump,
              onPlace: (place, _) => places.add(place),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    await again((line: 10, anchor: null, number: 2));
    expect(drawn(tester).first, 'line 10', reason: 'the file shown already');
    await again(null);
    expect(drawn(tester).first, 'line 10', reason: 'the jump spent');
  });

  // Task 406: `notes.md#раздел` shows its heading at the top, as `#раздел`
  // inside the file does; a section no heading has leaves the file where
  // it is.
  viewTest('a jump to a section shows its heading at the top', (tester) async {
    final text = [
      for (var i = 1; i <= 30; i++) 'line $i',
      '',
      '## Ошибки и сбои',
      '',
      for (var i = 31; i <= 60; i++) 'line $i',
    ].join('\n');
    final places = <int>[];
    await show(
      tester,
      text,
      jump: (
        line: null,
        anchor: '%D0%9E%D1%88%D0%B8%D0%B1%D0%BA%D0%B8-%D0%B8-%D1%81%D0%B1%D0%BE%D0%B8',
        number: 1,
      ),
      onPlace: places.add,
    );
    expect(drawn(tester).first, '## Ошибки и сбои');
    expect(places.last, mdLineStart(text, 32));
  });

  viewTest('a jump to a section no heading has stays where it is', (
    tester,
  ) async {
    final text = [for (var i = 1; i <= 60; i++) 'line $i'].join('\n');
    final places = <int>[];
    await show(
      tester,
      text,
      jump: (line: null, anchor: 'nowhere', number: 1),
      onPlace: places.add,
    );
    expect(drawn(tester).first, 'line 1');
    expect(places, isNot(contains(greaterThan(0))));
  });

  // The owner, 2026-11-17: «можем подсвечивать нужную строку, чтобы
  // подсветка постепенно гасла?».
  viewTest('the line jumped to lights up and fades', (tester) async {
    final text = [for (var i = 1; i <= 60; i++) 'line $i'].join('\n');
    await show(tester, text, jump: (line: 30, anchor: null, number: 1));
    final render = mdGridUnder(tester, grid);
    final layout = render.mdLayout!;
    expect(drawn(tester).first, 'line 30');
    expect(render.flashOf(layout.line(29)), 1);
    expect(render.flashOf(layout.line(28)), 0, reason: 'its line alone');
    expect(render.flashOf(layout.line(30)), 0);

    await tester.pump(MdGridViewState.flashTime * 0.2);
    expect(render.flashOf(layout.line(29)), 1, reason: 'lit a while');
    await tester.pump(MdGridViewState.flashTime * 0.4);
    final half = render.flashOf(layout.line(29));
    expect(half, inExclusiveRange(0, 1), reason: 'fading');
    await tester.pump(MdGridViewState.flashTime * 0.5);
    expect(render.flashOf(layout.line(29)), 0, reason: 'gone');
  });

  viewTest('the text is shown as is, marks kept', (tester) async {
    await show(tester, '# A\n**b**\n');
    expect(drawn(tester), ['# A', '**b**']);
    final heading = mdGridUnder(tester, grid).mdLayout!.line(0);
    expect(heading.inks.first & MdInk.bold, MdInk.bold);
  });

  // TODO.md, the owner's, «верни зеленый заголовкам», and their word of
  // 2026-11-11 after it, «в файле только!»: a session's answer keeps them
  // blue.
  viewTest("a file's headings are green", (tester) async {
    await show(tester, '# A\n');
    expect(mdGridUnder(tester, grid).mdPaint.accentHeadings, isTrue);
  });

  viewTest('the text look drops the marks', (tester) async {
    await show(tester, '# A\n**b**\n', look: MdLook.text);
    expect(drawn(tester), ['A', 'b']);
  });

  // «прячь комментарии в режиме Текст, в Исходнике пусть остаются» (the
  // owner, task 77, 2026-12-04).
  const commented = '# Workflow\n<!-- saqlume-workflow: 4 -->\nFirst.\n';
  viewTest('the text look hides an HTML comment', (tester) async {
    await show(tester, commented, look: MdLook.text);
    expect(drawn(tester), ['Workflow', 'First.']);
  });

  viewTest('the source look keeps an HTML comment', (tester) async {
    await show(tester, commented);
    expect(drawn(tester), [
      '# Workflow',
      '<!-- saqlume-workflow: 4 -->',
      'First.',
    ]);
  });

  viewTest('the top of the text look is the start of the file, its comment '
      'too, for the source look to show', (tester) async {
    const text = '<!-- saqlume-workflow: 4 -->\nFirst.\n';
    await show(tester, text, look: MdLook.text);
    expect(drawn(tester), ['First.']);
    final place = mdGridUnder(tester, grid).topSource;
    expect(place, 0);
    // The source look, opened at that place, as a tab's look is switched.
    await show(tester, text, place: place);
    expect(drawn(tester).first, '<!-- saqlume-workflow: 4 -->');
  });

  viewTest('a file of comments alone is shown in either look', (tester) async {
    const comments = '<!-- saqlume-workflow: extends -->\n<!-- A hint. -->\n';
    const lines = ['<!-- saqlume-workflow: extends -->', '<!-- A hint. -->'];
    await show(tester, comments);
    expect(drawn(tester), lines);
    // The text look reads them as a paragraph, wrapped to the view.
    await show(tester, comments, look: MdLook.text);
    expect(drawn(tester).first, startsWith(lines.first));
  });

  viewTest('a table is shown aligned', (tester) async {
    await show(
      tester,
      '| Файл | Строк | Автор |\n'
      '|---|---|---|\n'
      '| main.dart | 120 | я |\n'
      '| app.dart | 45 | агент |\n',
    );
    expect(drawn(tester), [
      '| Файл      | Строк | Автор |',
      '|-----------|-------|-------|',
      '| main.dart | 120   | я     |',
      '| app.dart  | 45    | агент |',
    ]);
  });

  viewTest('a long line wraps, a table scrolls sideways', (tester) async {
    final long = List.filled(40, 'word').join(' ');
    await show(
      tester,
      'short\n$long\n\n| a | b |\n|---|---|\n| ${'x' * 80} | y |\n',
      size: const Size(300, 400),
    );
    final lines = drawn(tester);
    expect(lines.first, 'short');
    expect(
      lines.where((line) => line.startsWith('word')).length,
      greaterThan(1),
    );
    final layout = mdGridUnder(tester, grid).mdLayout!;
    expect(layout.sideways(0), isFalse);
    expect(layout.sideways(1), isTrue);
  });

  // The owner on 2026-11-22: «делай шаг 3 — файлы кода во вкладке».
  viewTest('a code file takes its tones as they come, the old ones till '
      'the change', (tester) async {
    final asked = <(String, Completer<Uint8List?>)>[];
    Future<Uint8List?> tonesOf(String code, String language) {
      final done = Completer<Uint8List?>();
      asked.add(('$language: $code', done));
      return done.future;
    }

    Uint8List cut(String code) => codeTones(code, codeGrammar('dart')!);
    MdGridView view() => tester.widget<MdGridView>(grid);
    int toneAt(String text, String word) {
      final layout = mdGridUnder(tester, grid).mdLayout!;
      final place = layout.placeOf(text.indexOf(word))!;
      return MdInk.toneOf(layout.line(place.line).inks[place.unit]);
    }

    const first = 'var a = 1;\nvar b = 2;\n';
    final document = await show(
      tester,
      first,
      language: 'dart',
      tonesOf: tonesOf,
    );
    expect(asked.map((ask) => ask.$1), ['dart: $first']);
    expect(view().tones, isNull);
    expect(toneAt(first, 'var'), CodeTone.none);
    asked.single.$2.complete(cut(first));
    // The answer comes in a microtask, after the frame pump draws.
    await tester.pump();
    await tester.pump();
    expect(view().tones, cut(first));
    expect(toneAt(first, 'var'), CodeTone.keyword);
    expect(toneAt(first, '2'), CodeTone.number);

    const second = 'var a = 1;\nvar c = 3;\n';
    final before = document.reads;
    File(path).writeAsStringSync(second);
    await settleIo(tester, () => document.reads > before);
    await tester.pump();
    expect(asked.map((ask) => ask.$1), ['dart: $first', 'dart: $second']);
    expect(drawn(tester), ['var a = 1;', 'var c = 3;']);
    expect(toneAt(second, 'var c'), CodeTone.keyword, reason: 'kept');
    expect(toneAt(second, '3'), CodeTone.none, reason: 'past the change');
    asked.last.$2.complete(cut(second));
    // The answer comes in a microtask, after the frame pump draws.
    await tester.pump();
    await tester.pump();
    expect(toneAt(second, '3'), CodeTone.number);
  });

  viewTest('a code file numbers its lines in a column of their own', (
    tester,
  ) async {
    final text = [
      for (var i = 1; i <= 12; i++)
        i == 3 ? 'var long = "${'x' * 300}";' : 'var a$i = $i;',
    ].join('\n');
    await show(
      tester,
      text,
      language: 'dart',
      tonesOf: (code, language) async => null,
    );
    final render = mdGridUnder(tester, grid);
    final cell = render.cellSize;
    final numbers = [for (var i = 1; i <= 12; i++) '$i'.padLeft(2)];
    expect(render.numbers, numbers);
    expect(render.gutter, 4 * cell.width, reason: 'two digits, two cells');
    expect(render.left, render.side + render.gutter);
    expect(drawn(tester).first, 'var a1 = 1;', reason: 'not in the text');

    final origin = tester.getTopLeft(grid);
    // The text goes sideways, the numbers stay.
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(
      pointer.hover(origin + Offset(200, cell.height * 2.5)),
    );
    await tester.sendEventToBinding(pointer.scroll(const Offset(60, 0)));
    await tester.pump();
    expect(render.sidewaysOf(0), 60);
    expect(render.numbers, numbers);

    // A press on the numbers is where the shown text starts, not in what
    // went sideways under them.
    final view = tester.state<MdGridViewState>(grid);
    final y = cell.height * 2.5;
    final shown = view.sourceAt(origin + Offset(render.left + 1, y))!;
    expect(shown, greaterThan(text.indexOf('var long')));
    expect(view.sourceAt(origin + Offset(render.side + 5, y)), shown);

    await show(tester, 'plain\n', plain: true);
    final plain = mdGridUnder(tester, grid);
    expect(plain.gutter, 0);
    expect(plain.numbers, isEmpty);
  });

  // The owner, 2026-12-13: «в md в режиме исходника показывать номера
  // строк».
  viewTest('a markdown file numbers its source lines in the source look', (
    tester,
  ) async {
    final text = [
      '# Title',
      '',
      'word ' * 60,
      '',
      for (var i = 5; i <= 12; i++) '- item $i',
    ].join('\n');
    await show(tester, text, size: const Size(300, 600));
    final render = mdGridUnder(tester, grid);
    final cell = render.cellSize;
    expect(render.gutter, 4 * cell.width, reason: 'two digits, two cells');
    expect(drawn(tester).first, '# Title', reason: 'not in the text');
    final lines = drawn(tester).length;
    final wraps = lines - 12;
    expect(wraps, greaterThan(1), reason: 'the long line wraps');
    // A source line's number is on its first line, none on its wraps.
    expect(render.numbers, [
      ' 1',
      ' 2',
      ' 3',
      for (var i = 0; i < wraps; i++) '  ',
      for (var i = 4; i <= 12; i++) '$i'.padLeft(2),
    ]);

    // Scrolled into the wraps, the line under them has its own number.
    final origin = tester.getTopLeft(grid);
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(
      pointer.hover(origin + const Offset(50, 50)),
    );
    await tester.sendEventToBinding(pointer.scroll(Offset(0, cell.height * 3)));
    await tester.pump();
    expect(render.viewTop, cell.height * 3);
    expect(render.numbers.first, '  ', reason: 'a wrap of line 3');
    expect(render.numbers.firstWhere((n) => n.trim().isNotEmpty), ' 4');

    // A press on the numbers is at the start of the line beside them.
    final view = tester.state<MdGridViewState>(grid);
    final y = cell.height * (wraps + 1.5);
    final item = text.indexOf('- item 5');
    expect(view.sourceAt(origin + Offset(render.left + 1, y)), item);
    expect(view.sourceAt(origin + Offset(render.side + 1, y)), item);

    await show(tester, text, size: const Size(300, 600), look: MdLook.text);
    final rich = mdGridUnder(tester, grid);
    expect(rich.gutter, 0, reason: 'the text look has none');
    expect(rich.numbers, isEmpty);
  });

  // A table scrolled sideways goes under the line numbers: a press on them
  // takes nothing hidden there, neither a link nor a cell.
  viewTest('a press on the line numbers takes nothing gone under them', (
    tester,
  ) async {
    File('$dir/b.md').writeAsStringSync('');
    await show(
      tester,
      '| f | g |\n|---|---|\n| [x](b.md) | ${'y' * 200} |\n',
      size: const Size(300, 400),
    );
    final render = mdGridUnder(tester, grid);
    final cell = render.cellSize;
    final origin = tester.getTopLeft(grid);
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(
      pointer.hover(origin + Offset(150, cell.height * 2.5)),
    );
    await tester.sendEventToBinding(pointer.scroll(Offset(cell.width * 6, 0)));
    await tester.pump();
    expect(render.sidewaysOf(0), cell.width * 6);
    // Under the numbers' middle: column 4 of the table, `]` of the link.
    final numbers = origin + Offset(render.side + 1.5 * cell.width, 0);
    await cmdTap(tester, numbers + Offset(0, cell.height * 2.5));
    expect(tabbed, isEmpty);
    // At the numbers' left edge on the header: column 3, inside its cell `f`.
    await cmdTap(tester, numbers + Offset(-1.3 * cell.width, cell.height * .5));
    expect(render.cells, isEmpty);
    // The link where it shows, its `b` at column 6, still opens.
    await cmdTap(tester, at(tester, 2, 0.5));
    expect(tabbed, ['$dir/b.md']);
  }, variant: macOS);

  // The owner, 2026-11-30: «да, делай коды ANSI в журналах».
  viewTest('a log is drawn in its escape codes\' colours, not with them', (
    tester,
  ) async {
    const esc = '\x1B';
    final document = await show(
      tester,
      'ok $esc[32mgreen$esc[0m\n',
      plain: true,
    );
    expect(drawn(tester), ['ok green']);
    int foregroundAt(int unit) => mdAnsiLook(
      MdInk.ansiOf(mdGridUnder(tester, grid).mdLayout!.line(0).inks[unit]),
    ).foreground;
    expect(foregroundAt(0), MdAnsiColour.none);
    expect(foregroundAt(3), 2);

    // Its codes alone change: the same words, in the new colour.
    const recoloured = 'ok $esc[31mgreen$esc[0m\n';
    File('$path.tmp')
      ..writeAsStringSync(recoloured)
      ..renameSync(path);
    // The `.tmp` written is a change in the folder too: its re-read can come
    // before the rename and read the old text.
    await settleIo(tester, () => document.text == recoloured);
    await tester.pump();
    expect(drawn(tester), ['ok green']);
    expect(foregroundAt(3), 1);
  });

  // The owner, 2026-11-30: «сделай и подсветку json для saqlume.log».
  viewTest('a log of JSON lines is in json\'s tones, wrapped as a log', (
    tester,
  ) async {
    final asked = <String>[];
    Future<Uint8List?> tonesOf(String code, String language) async {
      asked.add(language);
      return codeTones(code, codeGrammar(language)!);
    }

    final line =
        '{"component":"runtime","level":"info","status":"ready",'
        '"timestamp":"2026-11-21T08:54:31.213Z","count":${'1' * 60}}';
    final text = '$line\n$line\n';
    await show(
      tester,
      text,
      size: const Size(400, 400),
      plain: true,
      tonesOf: tonesOf,
    );
    await tester.pump();
    await tester.pump();
    expect(asked, ['json']);
    final render = mdGridUnder(tester, grid);
    final layout = render.mdLayout!;
    int toneAt(String word) {
      final place = layout.placeOf(text.indexOf(word))!;
      return MdInk.toneOf(layout.line(place.line).inks[place.unit]);
    }

    expect(toneAt('"component"'), CodeTone.type);
    expect(toneAt('"runtime"'), CodeTone.string);
    expect(toneAt('111'), CodeTone.number);
    // A log still: its long lines wrapped, no numbers beside them.
    expect(layout.lineCount, greaterThan(2));
    expect(render.gutter, 0);

    await show(tester, '00:01 +1: passed\n', plain: true, tonesOf: tonesOf);
    expect(asked, ['json'], reason: 'a log of words is not asked about');
  });

  // The owner, 2026-11-30: «сделай и разбор при открытии в изоляте»; a log
  // of 18 MB held the window half a second reading its codes and lines.
  viewTest('a long log is read away from the window, in its colours', (
    tester,
  ) async {
    const esc = '\x1B';
    String logOf(String word) => [
      for (var i = 0; i < 4000; i++)
        '$word $i $esc[38;5;${i.isEven ? 141 : 142}mok$esc[0m ${'x' * 60}\n',
    ].join();
    final text = logOf('line');
    expect(text.length, greaterThan(mdReadAwayFrom));
    final places = <int>[];
    final document = await show(
      tester,
      text,
      size: const Size(1000, 400),
      plain: true,
      jump: (line: 3, anchor: null, number: 1),
      onPlace: places.add,
    );
    Future<void> readAway(String first) => settleIo(
      tester,
      () => drawn(tester).isNotEmpty && drawn(tester).first.startsWith(first),
    );
    await readAway('line');
    final render = mdGridUnder(tester, grid);
    final layout = render.mdLayout!;
    final stripped = layout.doc.text;
    expect(stripped, isNot(contains(esc)));
    expect(drawn(tester).first, startsWith('line 2 ok xxx'), reason: 'jumped');
    expect(places.first, stripped.indexOf('line 2 '));
    int foregroundAt(String word) {
      final place = layout.placeOf(stripped.indexOf(word))!;
      return mdAnsiLook(MdInk.ansiOf(layout.line(place.line).inks[place.unit]))
          .foreground;
    }

    expect(foregroundAt('ok xxx'), 141);
    expect(foregroundAt('line 1 '), MdAnsiColour.none);
    final odd = layout.placeOf(stripped.indexOf('line 1 ') + 7)!;
    expect(
      mdAnsiLook(MdInk.ansiOf(layout.line(odd.line).inks[odd.unit])).foreground,
      142,
    );

    // Written again, read away again: the new text shows.
    final again = logOf('row');
    File('$path.tmp')
      ..writeAsStringSync(again)
      ..renameSync(path);
    await settleIo(tester, () => document.text == again);
    await readAway('row');
    expect(drawn(tester), isNotEmpty);
    expect(
      mdGridUnder(tester, grid).mdLayout!.doc.text,
      startsWith('row 0 ok'),
    );
    // Counted down to the end, between frames, as the grid lays it out.
    final last = mdGridUnder(tester, grid).mdLayout!;
    for (var i = 0; i < 1000 && !last.complete; i++) {
      await tester.pump(Duration.zero);
    }
    expect(last.complete, isTrue);
  });

  // Task 302: `docs/architecture.md`, 728 KB, held the window reading its
  // blocks before its first lines; a markdown file from 256 KiB is read away
  // from the window, as a long log is.
  viewTest('a long markdown file is read away from the window', (tester) async {
    final text = [
      for (var i = 0; i < 3000; i++) '# Part $i\n\nwords ${'x' * 80}',
    ].join('\n\n');
    expect(text.length, greaterThan(mdReadAwayFrom));
    await show(tester, text, size: const Size(1000, 400), look: MdLook.text);
    await settleIo(
      tester,
      () => drawn(tester).isNotEmpty && drawn(tester).first == 'Part 0',
    );
    final layout = mdGridUnder(tester, grid).mdLayout!;
    expect(layout.doc.text, text);
    expect(layout.doc.hidesComments, isTrue);
    expect(layout.countsDown, isTrue);
    // Gone, its count between frames left with nothing to count.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
  });

  // The review of task 302's design: a tab shown again read its file away
  // from the window anew, and its doc and the layout counted for it were
  // left behind: an empty frame, and a count down to its place again.
  for (final plain in [false, true]) {
    viewTest('a long ${plain ? 'log' : 'markdown file'} shown again takes '
        'its doc and its layout at once', (tester) async {
      final text = plain
          ? [for (var i = 0; i < 4000; i++) 'line $i ${'x' * 80}\n'].join()
          : [for (var i = 0; i < 3000; i++) '# Part $i\n\nwords ${'x' * 80}']
                .join('\n\n');
      final first = plain ? 'line 0' : 'Part 0';
      await show(
        tester,
        text,
        size: const Size(1000, 400),
        look: MdLook.text,
        plain: plain,
      );
      await settleIo(
        tester,
        () => drawn(tester).isNotEmpty && drawn(tester).first.startsWith(first),
      );
      final layout = mdGridUnder(tester, grid).mdLayout!;

      // Another page over it, then the tab again, its file read anew.
      await tester.pumpWidget(const SizedBox());
      await show(
        tester,
        text,
        size: const Size(1000, 400),
        look: MdLook.text,
        plain: plain,
      );
      expect(drawn(tester), isNotEmpty, reason: 'no empty frame');
      expect(drawn(tester).first, startsWith(first));
      final again = mdGridUnder(tester, grid).mdLayout!;
      expect(again.doc, same(layout.doc));
      expect(again, same(layout));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(Duration.zero);
    });
  }

  viewTest('a file saved by rename shows its new text', (tester) async {
    final document = await show(tester, 'old\n');
    File('$path.tmp')
      ..writeAsStringSync('new\n')
      ..renameSync(path);
    await settleIo(tester, () => document.text == 'new\n');
    await tester.pump();
    expect(drawn(tester), ['new']);
  });

  viewTest('a deleted file keeps its last text under a note', (tester) async {
    final document = await show(tester, 'kept\n');
    File(path).deleteSync();
    await settleIo(tester, () => document.state == WatchedFileState.missing);
    await tester.pump();
    expect(drawn(tester), ['kept']);
    expect(
      find.text('The file is gone; this is what was read last'),
      findsOneWidget,
    );
  });

  viewTest("Cmd-click on a link opens it from the file's folder", (
    tester,
  ) async {
    File('$dir/b.md').writeAsStringSync('');
    await show(tester, '[x](b.md)\n');
    await cmdTap(tester, at(tester, 0, 1.5));
    expect(tabbed, ['$dir/b.md']);
  }, variant: macOS);

  viewTest('Cmd-click on a path in plain text opens it', (tester) async {
    File('$dir/docs/b.md').createSync(recursive: true);
    await show(tester, 'docs/b.md\n');
    await cmdTap(tester, at(tester, 0, 2.5));
    expect(tabbed, ['$dir/docs/b.md']);
  }, variant: macOS);

  /// The design: «Относительный путь в ссылке считается от папки файла,
  /// как в Markdown; голый путь в тексте — так же, как в консоли».
  viewTest("a bare path is read from the session's folder", (tester) async {
    path = '$dir/docs/records/a.md';
    File(path).createSync(recursive: true);
    File('$dir/lib/b.md').createSync(recursive: true);
    await show(tester, 'see lib/b.md\n', folder: dir);
    await cmdTap(tester, at(tester, 0, 6.5));
    expect(tabbed, ['$dir/lib/b.md']);
  }, variant: macOS);

  viewTest("a link's relative path is the file's, asked about as the "
      "session's", (tester) async {
    final editor = _Editor();
    links.editor = editor;
    path = '$dir/proj/docs/a.md';
    File(path).createSync(recursive: true);
    File('$dir/proj/lib/b.csv').createSync(recursive: true);
    File('$dir/other/c.csv').createSync(recursive: true);
    await show(
      tester,
      '[b](../lib/b.csv)\n\n[c](../../other/c.csv)\n',
      folder: '$dir/proj',
    );
    await cmdTap(tester, at(tester, 0, 1.5));
    expect(editor.edited, ['$dir/proj/lib/b.csv']);
    expect(editor.asked, isEmpty);
    await cmdTap(tester, at(tester, 2, 1.5));
    expect(editor.asked, ['$dir/other/c.csv']);
  }, variant: macOS);

  viewTest('Cmd-click on #anchor scrolls to its heading', (tester) async {
    await show(
      tester,
      [
        '[go](#far-away)',
        for (var i = 0; i < 80; i++) 'line $i',
        '# Far away',
      ].join('\n'),
      size: const Size(600, 200),
    );
    expect(drawn(tester), isNot(contains('# Far away')));
    await cmdTap(tester, at(tester, 0, 1.5));
    expect(drawn(tester), contains('# Far away'));
    expect(tabbed, isEmpty);
    expect(opened, isEmpty);
  }, variant: macOS);

  /// The owner's word of 2026-11-10: «сейчас клавиатурная прокрутка
  /// не работает и после щелчка».
  viewTest('after a click the keys scroll the file', (tester) async {
    await show(
      tester,
      [for (var i = 0; i < 200; i++) 'line $i'].join('\n'),
      size: const Size(600, 200),
    );
    final position = tester
        .state<ScrollableState>(
          find.descendant(of: grid, matching: find.byType(Scrollable)),
        )
        .position;
    await tester.tapAt(at(tester, 2, 2), kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 500));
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
    final end = await press(LogicalKeyboardKey.end);
    expect(end, mdGridUnder(tester, grid).textEnd, reason: 'the text\'s end');
    expect(await press(LogicalKeyboardKey.home), 0);
  }, variant: macOS);

  /// «в vscode документ можно пролистать ниже границы документа … так,
  /// что наверху остаётся только одна строка» (the owner, 2026-11-26).
  viewTest('the file scrolls on until its last line is at the top', (
    tester,
  ) async {
    await show(
      tester,
      [for (var i = 0; i < 40; i++) 'line $i'].join('\n'),
      size: const Size(600, 200),
    );
    final position = tester
        .state<ScrollableState>(
          find.descendant(of: grid, matching: find.byType(Scrollable)),
        )
        .position;
    final view = mdGridUnder(tester, grid);
    final pitch = view.cellSize.height;
    expect(view.textEnd, 40 * pitch - view.size.height);
    expect(position.maxScrollExtent, 39 * pitch);

    position.jumpTo(position.maxScrollExtent);
    await tester.pump();
    final drawn = mdGridDrawn(tester, grid);
    expect(drawn.first.trim(), 'line 39');
    expect(drawn.skip(1).every((line) => line.trim().isEmpty), isTrue);
  });

  viewTest('a short file scrolls its last line up to the top too', (
    tester,
  ) async {
    await show(tester, 'one\ntwo\nthree', size: const Size(600, 200));
    final position = tester
        .state<ScrollableState>(
          find.descendant(of: grid, matching: find.byType(Scrollable)),
        )
        .position;
    final view = mdGridUnder(tester, grid);
    expect(view.textEnd, 0);
    expect(position.maxScrollExtent, 2 * view.cellSize.height);
  });

  viewTest('a plain click opens nothing', (tester) async {
    File('$dir/b.md').writeAsStringSync('');
    await show(tester, '[x](b.md)\n');
    await tester.tapAt(at(tester, 0, 1.5), kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 500));
    expect(tabbed, isEmpty);
    expect(opened, isEmpty);
  }, variant: macOS);
}

final class _Opener implements LinkOpener {
  _Opener(this.opened);

  final List<Uri> opened;

  @override
  Future<bool> open(Uri target) async {
    opened.add(target);
    return true;
  }

  @override
  Future<bool> select(String path) async => true;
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
