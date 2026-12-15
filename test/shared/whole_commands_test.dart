import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/shared/whole_commands.dart';

import '../support/selected_words.dart';

void main() {
  /// «в пикере в шапке беседы команда /handoff некорректно перенеслась»
  /// (the owner's task 257): a joiner after a command's slash, nowhere else.
  test('joins the slash of a command, not of a path or an address', () {
    String shown(String text) =>
        wholeCommands(text)
            .replaceAll(wordJoiner, '^')
            .replaceAll(breakBefore, '|');
    expect(shown('/handoff'), '/^handoff');
    expect(shown('Push: Да; /handoff: Нет'), 'Push: Да; |/^handoff: Нет');
    expect(shown('(/end) и «/handoff»'), '(/^end) и «/^handoff»');
    expect(shown('/superpowers:brainstorm'), '/^superpowers:brainstorm');
    expect(shown('/Users/me/x.dart'), '/^Users/me/x.dart');
    expect(shown('and/or lib/app'), 'and/or lib/app');
    expect(shown('https://example.com/a'), 'https://example.com/a');
    expect(shown('./run ../up ~/home'), './run ../up ~/home');
    expect(shown('a / b //c /'), 'a / b //c /');
    expect(shown('нет косой'), 'нет косой');
    // A name with dashes is whole too (review of task 257, finding 2).
    expect(shown('/skill-creator x-y'), '/^skill-^creator x-y');
    expect(shown('/a-b-c-'), '/^a-^b-^c-');
    expect(shown('/lib-x/app'), '/^lib-^x/app');
    expect(
      withoutJoiners(wholeCommands('зову /handoff и /end')),
      'зову /handoff и /end',
    );
  });

  /// A selection that stops after the space before a command takes the
  /// zero width space with it, and loses it (review of task 257, finding
  /// 3).
  test('what a selection cut short holds goes out as written', () {
    expect(withoutJoiners('зову $breakBefore'), 'зову ');
    expect(withoutJoiners('зову $breakBefore\nдальше'), 'зову \nдальше');
    expect(withoutJoiners('$breakBefore/'), '/');
    expect(withoutJoiners('a${breakBefore}b'), 'a${breakBefore}b');
  });

  /// The engine's own breaking, in the test's type, each letter a square
  /// of the size: «xx /handoff» at a width that holds «xx /» but not the
  /// whole broke after the slash.
  testWidgets('a paragraph wraps before the command, not after its slash', (
    tester,
  ) async {
    List<String> lines(String text, {double width = 85}) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: const TextStyle(fontSize: 10, fontFamily: 'FlutterTest'),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: width);
      final said = <String>[];
      var from = 0;
      while (from < text.length) {
        final line = painter.getLineBoundary(TextPosition(offset: from));
        said.add(text.substring(line.start, line.end));
        from = line.end;
      }
      painter.dispose();
      return said;
    }

    expect(lines('xx /handoff'), ['xx /', 'handoff'], reason: 'the engine');
    expect(lines(wholeCommands('xx /handoff')), [
      'xx $breakBefore',
      '/${wordJoiner}handoff',
    ]);
    // The engine breaks after a dash too: a command's name keeps its own
    // (review of task 257, finding 2).
    expect(lines('xx /skill-creator', width: 160), [
      'xx /skill-',
      'creator',
    ], reason: 'the engine');
    expect(lines(wholeCommands('xx /skill-creator'), width: 160), [
      'xx $breakBefore',
      '/${wordJoiner}skill-${wordJoiner}creator',
    ]);
  });

  /// What a selection copies goes out as it was written.
  testWidgets(
    'a selection copies without the joiners',
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    (tester) async {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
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
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Material(
            child: SelectionArea(
              focusNode: focus,
              child: CopiedAsWritten(
                child: Column(
                  children: [
                    Text(wholeCommands('зову /handoff')),
                    Text(wholeCommands('потом /end')),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      focus.requestFocus();
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
      await tester.pump();
      expect(copied, isNotEmpty);
      expect(copied.last, contains('/handoff'));
      expect(copied.last, contains('/end'));
      expect(copied.last, isNot(contains(wordJoiner)));
      expect(copied.last, isNot(contains(breakBefore)));
    },
  );

  /// Words copied from a card ran on into one line, «Stages on the
  /// card#24 · 24-taskREVIEW» (task 363): they go out as they stand on the
  /// screen, the words of a row a space apart, each row on a line.
  group('a selection copies its words as they stand', () {
    final page = find.byKey(const Key('page'));

    Future<void> pump(WidgetTester tester, Widget child, {double? width}) =>
        tester.pumpWidget(
          MaterialApp(
            home: Material(
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: width,
                  child: SelectionArea(
                    child: CopiedAsWritten(
                      child: KeyedSubtree(
                        key: const Key('page'),
                        child: DefaultTextStyle(
                          style: const TextStyle(
                            fontSize: 10,
                            fontFamily: 'FlutterTest',
                          ),
                          child: child,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

    testWidgets('rows on lines, the words of a row a space apart', (
      tester,
    ) async {
      await pump(
        tester,
        const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('title'),
            Row(children: [Text('label'), SizedBox(width: 8), Text('value')]),
            Text('foot'),
          ],
        ),
      );
      expect(await copiedWhole(tester, page), 'title\nlabel value\nfoot');
    });

    testWidgets('a label keeps its value beside it in columns', (tester) async {
      await pump(
        tester,
        const Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Column(children: [Text('cpu'), Text('memory')]),
            SizedBox(width: 8),
            Column(children: [Text('12%'), Text('40 MB')]),
          ],
        ),
      );
      expect(await copiedWhole(tester, page), 'cpu 12%\nmemory 40 MB');
    });

    testWidgets('a row holds words of any size and height', (tester) async {
      await pump(
        tester,
        const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // On one base line.
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text('name', style: TextStyle(fontSize: 30)),
                Text('small'),
                Text('middle', style: TextStyle(fontSize: 16)),
              ],
            ),
            // A label set a little lower than its value, which Flutter's own
            // order takes for the row under it.
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(padding: EdgeInsets.only(top: 4), child: Text('label')),
                SizedBox(width: 8),
                Text('value'),
              ],
            ),
            // A label beside words of several lines.
            Row(
              children: [
                Text('says'),
                SizedBox(width: 8),
                SizedBox(width: 60, child: Text('one two three four')),
              ],
            ),
            Text('foot'),
          ],
        ),
      );
      expect(
        await copiedWhole(tester, page),
        'name small middle\nlabel value\nsays one two three four\nfoot',
      );
    });

    testWidgets('a command that wraps stays on one line', (tester) async {
      const command = 'git log --oneline /handoff main..task';
      await pump(
        tester,
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [const Text('run'), Text(wholeCommands(command))],
        ),
        width: 100,
      );
      expect(
        tester.getSize(find.text(wholeCommands(command))).height,
        greaterThan(20),
        reason: 'the case needs it wrapped',
      );
      expect(await copiedWhole(tester, page), 'run\n$command');
    });

    testWidgets('part of one text as it is, with nothing added', (
      tester,
    ) async {
      await pump(
        tester,
        const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [Text('one two three'), Text('foot')],
        ),
      );
      final line = tester.getTopLeft(find.text('one two three'));
      expect(
        await copiedByDrag(
          tester,
          page,
          from: line + const Offset(41, 5),
          to: line + const Offset(79, 5),
        ),
        'two ',
      );
    });

    testWidgets('from part of a row to part of another, up as down', (
      tester,
    ) async {
      await pump(
        tester,
        const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [Text('label'), SizedBox(width: 8), Text('value')]),
            Text('middle'),
            Row(children: [Text('other'), SizedBox(width: 8), Text('last')]),
          ],
        ),
      );
      final top = tester.getTopLeft(find.text('label')) + const Offset(21, 5);
      final end = tester.getTopLeft(find.text('last')) + const Offset(19, 5);
      const said = 'bel value\nmiddle\nother la';
      expect(await copiedByDrag(tester, page, from: top, to: end), said);
      expect(await copiedByDrag(tester, page, from: end, to: top), said);
    });

    testWidgets('a sign between words leaves nothing in them', (tester) async {
      await pump(
        tester,
        const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [Icon(Icons.check), Text('done'), Icon(Icons.close)]),
            Text.rich(
              TextSpan(
                children: [
                  WidgetSpan(child: Icon(Icons.star, size: 10)),
                  TextSpan(text: 'starred'),
                ],
              ),
            ),
          ],
        ),
      );
      expect(await copiedWhole(tester, page), 'done\nstarred');
    });

    testWidgets('words that bring their own space get no second', (
      tester,
    ) async {
      await pump(
        tester,
        const Row(children: [Text('5h'), Text(' · '), Text('7d')]),
      );
      expect(await copiedWhole(tester, page), '5h · 7d');
    });

    testWidgets('rows that scroll are rows too', (tester) async {
      await pump(
        tester,
        const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('title'),
            SizedBox(
              height: 25,
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text('label'),
                        SizedBox(width: 8),
                        Text('value'),
                      ],
                    ),
                    Text('second'),
                    Text('under the edge'),
                  ],
                ),
              ),
            ),
            Text('foot'),
          ],
        ),
      );
      expect(
        await copiedWhole(tester, page),
        'title\nlabel value\nsecond\nunder the edge\nfoot',
      );
    });
  });
}
