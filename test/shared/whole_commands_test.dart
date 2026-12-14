import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/shared/whole_commands.dart';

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
}
