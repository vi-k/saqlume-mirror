import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/app/localization_delegates.dart';
import 'package:saqlume/console/console_link.dart';
import 'package:saqlume/core/platform/places.dart';
import 'package:saqlume/core/platform/platform_keys.dart';
import 'package:saqlume/l10n/app_localizations.dart';
import 'package:saqlume/markdown/md_doc.dart';
import 'package:saqlume/markdown/md_grid_selection.dart';
import 'package:saqlume/markdown/md_grid_view.dart';
import 'package:saqlume/markdown/md_layout.dart';

import 'md_grid_helpers.dart';

/// A piece of an answer quoted into the prompt (the owner's task 646).
void main() {
  MdLayout layout(String text, {List<MdFrame> frames = const []}) => MdLayout(
    MdDoc.parse(text, frames: frames),
    look: MdLook.text,
    columns: 80,
  );

  /// [words] of [text] quoted, from the first of them to the last.
  String quoted(
    String text,
    String from,
    String to, {
    List<MdFrame> frames = const [],
  }) => mdQuoted(
    layout(text, frames: frames),
    MdSelection(text.indexOf(from), text.indexOf(to) + to.length),
  );

  group('what is chosen as a quote', () {
    test('words keep their marks, a list its items', () {
      expect(quoted('Раз **два** три', 'два', 'два'), '> **два**');
      expect(
        quoted('- один\n- два\n- три', 'один', 'два'),
        '> - один\n> - два',
      );
      expect(quoted('Раз.\n\nДва.', 'Раз', 'Два.'), '> Раз.\n>\n> Два.');
      expect(quoted('раз два три', 'два', 'два'), '> два');
    });

    // As the mock the owner accepted has it.
    test('one item alone is its words', () {
      expect(quoted('- один\n- **два**', 'два', 'два'), '> **два**');
      expect(quoted('1. раз два\n2. три', 'раз', 'два'), '> раз два');
      expect(quoted('- [ ] дело\n- два', 'дело', 'дело'), '> дело');
      expect(quoted('- а\n  - раз\n    два', 'раз', 'два'), '> раз\n> два');
      expect(quoted('> - раз\n> - два', 'два', 'два'), '> > два');
      expect(
        quoted('- раз\n\n  ```\n  код\n  ```\n', 'раз', 'код'),
        startsWith('> - раз'),
        reason: 'more than its words',
      );
    });

    test('a piece of a block of code is code', () {
      const text =
          'До\n\n```dart\nfinal a = 1;\nfinal b = 2;\nfinal c = 3;\n```\n';
      expect(
        quoted(text, 'final b', '= 2;'),
        '> ```dart\n> final b = 2;\n> ```',
      );
      expect(
        quoted(text, 'До', '= 1;'),
        '> До\n>\n> ```dart\n> final a = 1;\n> ```',
      );
      expect(
        quoted(text, 'final c', '= 3;'),
        '> ```dart\n> final c = 3;\n> ```',
      );
    });

    // The review of task 646, findings 6 and, under it, 11.
    test('a piece of code keeps how its lines stand', () {
      const text = '```py\nif a:\n    b()\n    c()\n```';
      expect(
        quoted(text, '    b()', 'c()'),
        '> ```py\n>     b()\n>     c()\n> ```',
      );
      expect(
        quoted(text, 'b()', 'c()'),
        '> ```py\n>     b()\n>     c()\n> ```',
        reason: 'the lines under it keep theirs',
      );
      expect(quoted(text, 'b()', 'b()'), '> ```py\n> b()\n> ```');
      expect(
        quoted(text, 'c()', 'c()'),
        '> ```py\n> c()\n> ```',
        reason: 'under the last line is its fence, no code',
      );
      expect(
        quoted('> ```\n>   a\n>   b\n> ```', '  a', 'b'),
        '> > ```\n> >   a\n> >   b\n> > ```',
      );
    });

    test("the code's own > is no bar", () {
      expect(
        quoted('> ```\n> >file some words\n> ```', 'some', 'words'),
        '> > ```\n> > some words\n> > ```',
      );
    });

    test('a quote inside keeps its bars, a piece of its line too', () {
      const text = '> раз два\n> три четыре';
      expect(quoted(text, 'четыре', 'четыре'), '> > четыре');
      expect(quoted(text, 'раз', 'четыре'), '> > раз два\n> > три четыре');
      const code = '> ```\n> aaa\n> bbb\n> ```';
      expect(quoted(code, 'bbb', 'bbb'), '> > ```\n> > bbb\n> > ```');
    });

    test('entries stand apart, with what nobody said left out', () {
      const text = 'Один  \nEsc вернёт\n\nДва\n\nОтветов: 2';
      final under = text.indexOf('  \nEsc') + 3;
      final replies = text.indexOf('Ответов');
      final frames = [
        MdFrame(
          start: 0,
          mark: '❯',
          unsaid: [(start: under, end: under + 'Esc вернёт'.length)],
        ),
        MdFrame(
          start: text.indexOf('Два'),
          mark: '⏺',
          aside: '10:00',
          unsaid: [(start: replies, end: text.length)],
        ),
      ];
      expect(
        quoted(text, 'Один', 'Ответов: 2', frames: frames),
        '> Один\n>\n> Два',
      );
      expect(quoted(text, 'Ответов', '2', frames: frames), isEmpty);
      expect(quoted(text, 'вернёт', 'Два', frames: frames), '> Два');
    });

    // The tracker takes a line with no `>` for the owner's own words.
    test('every line has its mark, whatever breaks it', () {
      expect(
        mdQuote('а\u2028б\u2029в\r\nг\rд\u0085е\u000Bж\u000Cз  \nи\n\nй'),
        '> а\n> б\n> в\n> г\n> д\n> е\n> ж\n> з\n> и\n>\n> й',
      );
      expect(mdQuote(' \n '), isEmpty);
    });
  });

  group('a block of code in a quote', () {
    test('is code behind the bar', () {
      const text = '> Слова\n> ```dart\n> a > b\n>\n>   c\n> ```\n> ещё';
      final doc = MdDoc.parse(text);
      expect(
        [for (final node in doc.nodes) (node.kind, node.quotes)],
        [
          (MdNodeKind.paragraph, 1),
          (MdNodeKind.code, 1),
          (MdNodeKind.paragraph, 1),
        ],
      );
      final code = doc.nodes[1];
      expect(
        [for (final line in code.content) text.substring(line.start, line.end)],
        ['a > b', '', '  c'],
      );
    });

    // The review of task 646, finding 1: drawing it threw.
    test('with no line in it is drawn', () {
      for (final text in ['> ```\n> ```', '> ```', '> ```\n\nпосле', '```']) {
        final drawn = layout(text);
        for (var i = 0; i < drawn.lineCount; i++) {
          final at = mdCaretAt(drawn, i, 1000);
          expect(at, inInclusiveRange(0, text.length), reason: text);
        }
      }
    });

    test('stands as far in as its fence', () {
      const text = '> - раз\n>   ```\n>   a\n>     b\n>   ```';
      final code = MdDoc.parse(text).nodes
          .singleWhere((node) => node.kind == MdNodeKind.code);
      expect(
        [for (final line in code.content) text.substring(line.start, line.end)],
        ['a', '  b'],
      );
    });

    test('left open it ends with its quote', () {
      const text = '> ```\n> a\n\nСвои **слова**\n\n| a |\n|---|\n| 1 |';
      final doc = MdDoc.parse(text);
      expect(
        [for (final node in doc.nodes) (node.kind, node.quotes)],
        [
          (MdNodeKind.code, 1),
          (MdNodeKind.paragraph, 0),
          (MdNodeKind.table, 0),
        ],
      );
    });

    test('a table drawn by its lines there takes nothing after it', () {
      const text = '> ```\n> | a |\n> |---|\n> | 1 |\n> ```\n\nпосле';
      final doc = MdDoc.parse(text);
      expect(
        [for (final node in doc.nodes) node.kind],
        [MdNodeKind.code, MdNodeKind.paragraph],
      );
    });
  });

  group('the menu and the key', () {
    final links = ConsoleLinks(
      opener: _Opener(),
      home: '/tmp',
      hostNames: const {},
      note: (_) {},
      beep: () {},
    );
    final grid = find.byType(MdGridView);
    final item = find.widgetWithText(MenuItemButton, 'Quote');
    final macOS = TargetPlatformVariant.only(TargetPlatform.macOS);
    late List<String> took;
    QuotePlace? place;

    setUp(() {
      took = [];
      place = QuotePlace(took.add);
    });

    Future<void> show(
      WidgetTester tester, {
      MdGridChosen? chosen,
      List<KeyEvent>? passed,
    }) async {
      final view = MdGridView(
        text: 'Раз два три',
        look: MdLook.text,
        folder: '/tmp',
        links: links,
        chosen: chosen,
        quoteTo: () => place,
      );
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: localizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Material(
            child: Focus(
              autofocus: chosen != null,
              onKeyEvent: (_, event) {
                // As the console over the page hands it its keys.
                if (chosen?.quoteOn(event) case final quoted?) return quoted;
                passed?.add(event);
                return KeyEventResult.ignored;
              },
              child: view,
            ),
          ),
        ),
      );
      await tester.pump();
    }

    void choose(WidgetTester tester) => tester
        .state<MdGridViewState>(grid)
        .debugSelect(const MdSelection(4, 7));

    Future<void> menu(WidgetTester tester) async {
      final render = mdGridUnder(tester, grid);
      await tester.tapAt(
        tester.getTopLeft(grid) +
            Offset(render.cellSize.width * 5, render.cellSize.height / 2),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
    }

    Future<void> press(WidgetTester tester) async {
      const meta = LogicalKeyboardKey.metaLeft;
      await tester.sendKeyDownEvent(meta, platform: 'macos');
      const key = LogicalKeyboardKey.quoteSingle;
      const at = PhysicalKeyboardKey.quote;
      await tester.sendKeyDownEvent(key, physicalKey: at);
      await tester.sendKeyRepeatEvent(key, physicalKey: at);
      await tester.sendKeyUpEvent(key, physicalKey: at);
      await tester.sendKeyUpEvent(meta, platform: 'macos');
      await tester.pump();
    }

    testWidgets('«Quote» takes it and lets the choice go', (tester) async {
      await show(tester);
      choose(tester);
      await tester.pump();
      await menu(tester);
      expect(
        tester.getTopLeft(item).dy,
        greaterThan(tester.getTopLeft(find.text('Copy Markdown')).dy),
      );
      await tester.tap(item);
      await tester.pumpAndSettle();
      expect(took, ['> два']);
      // Nothing chosen any more: the key has nothing to quote.
      await press(tester);
      expect(took, hasLength(1));
    }, variant: macOS);

    testWidgets('no item without a field, a grey one while it takes none', (
      tester,
    ) async {
      await show(tester);
      for (final (now, finds) in [
        (null, findsNothing),
        (const QuotePlace(null), findsOneWidget),
        (QuotePlace(took.add), findsOneWidget),
      ]) {
        // The field changes with no word to the page: it is asked as the
        // menu opens.
        place = now;
        choose(tester);
        await tester.pump();
        await press(tester);
        if (now?.take != null) {
          expect(took, ['> два']);
          choose(tester);
          await tester.pump();
        }
        await menu(tester);
        expect(item, finds);
        if (now != null) {
          expect(
            tester.widget<MenuItemButton>(item).onPressed,
            now.take == null ? isNull : isNotNull,
          );
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
      }
    }, variant: macOS);

    for (final own in [true, false]) {
      testWidgets(
        'the key quotes, ${own ? 'the page its own' : 'handed over'}',
        (tester) async {
          final passed = <KeyEvent>[];
          await show(
            tester,
            chosen: own ? null : MdGridChosen(),
            passed: passed,
          );
          if (own) {
            await tester.tap(grid, kind: PointerDeviceKind.mouse);
            await tester.pump();
          }
          choose(tester);
          await tester.pump();
          await press(tester);
          expect(took, ['> два']);
          // Its repeats and its release go no further: a console would type
          // them.
          expect(
            passed.where((e) => e.logicalKey == LogicalKeyboardKey.quoteSingle),
            isEmpty,
          );
          // With nothing chosen the key goes its way.
          await press(tester);
          expect(
            passed.where((e) => e.logicalKey == LogicalKeyboardKey.quoteSingle),
            hasLength(3),
          );
          expect(took, hasLength(1));
        },
        variant: macOS,
      );
    }

    // Flutter takes a letter of a Russian layout for the key's Latin one and
    // leaves `э` as it is.
    testWidgets('the key is found on other layouts', (tester) async {
      addTearDown(() => debugKeysSystem = null);
      const quote = PhysicalKeyboardKey.quote;
      const single = LogicalKeyboardKey.quoteSingle;
      const meta = LogicalKeyboardKey.metaLeft;
      const control = LogicalKeyboardKey.controlLeft;
      for (final (system, primary, other) in [
        (PlacesSystem.macos, meta, control),
        (PlacesSystem.linux, control, meta),
      ]) {
        debugKeysSystem = system;
        for (final (held, logical, at, is_) in [
          ([primary], single, quote, true),
          ([primary], const LogicalKeyboardKey(0x44d), quote, true),
          // Dvorak: `'` where QWERTY has Q, and `-` where it has `'`.
          ([primary], single, PhysicalKeyboardKey.keyQ, true),
          ([primary], LogicalKeyboardKey.minus, quote, false),
          (
            [primary],
            const LogicalKeyboardKey(0x44d),
            PhysicalKeyboardKey.keyQ,
            false,
          ),
          (<LogicalKeyboardKey>[], single, quote, false),
          ([other], single, quote, false),
          ([primary, other], single, quote, false),
          ([primary, LogicalKeyboardKey.shiftLeft], single, quote, false),
          ([primary, LogicalKeyboardKey.altLeft], single, quote, false),
        ]) {
          for (final key in held) {
            await tester.sendKeyDownEvent(key);
          }
          expect(
            isQuoteKey(
              KeyDownEvent(
                physicalKey: at,
                logicalKey: logical,
                timeStamp: Duration.zero,
              ),
            ),
            is_,
            reason: '$system: $held $logical at $at',
          );
          for (final key in held) {
            await tester.sendKeyUpEvent(key);
          }
        }
      }
    });
  });
}

final class _Opener implements LinkOpener {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
