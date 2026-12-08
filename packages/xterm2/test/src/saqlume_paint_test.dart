import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm2/src/ui/line_snapshot.dart';
import 'package:xterm2/src/ui/render.dart';
import 'package:xterm2/xterm.dart';

// Saqlume: what the view draws while Claude Code redraws (F10), how it
// draws its symbols (F5), and that it draws again only the lines that
// changed.

void main() {
  testWidgets('a paint under synchronized output shows the last whole frame', (
    tester,
  ) async {
    final shot = GlobalKey();
    final terminal = Terminal(platform: TerminalTargetPlatform.macos);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RepaintBoundary(key: shot, child: TerminalView(terminal)),
        ),
      ),
    );
    await tester.pump();
    Future<List<int>> picture() async {
      final boundary =
          shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final bytes = await tester.runAsync(() async {
        final image = await boundary.toImage();
        final data = await image.toByteData();
        image.dispose();
        return data!.buffer.asUint8List();
      });
      return bytes!;
    }

    const frameA = '\x1b[H\x1b[2JAAAAAAAA';
    terminal.write(frameA);
    await tester.pump();
    final whole = await picture();
    // The first write asks for a paint; the second begins frame B before it
    // comes, the way Claude Code opens each redraw.
    terminal.write(frameA);
    terminal.write('\x1b[?2026h\x1b[H\x1b[2JBB');
    await tester.pump();
    expect(await picture(), whole, reason: 'frame A, not half of frame B');

    // A program that never ends the update is drawn as it is after 150 ms.
    await tester.pump(const Duration(milliseconds: 200));
    expect(await picture(), isNot(whole));
  });

  test(
    'a symbol with an emoji form is drawn as text unless the program asks for '
    'the emoji',
    () {
      expect(
        prefersTextPresentation(0x23FA, null),
        isTrue,
        reason: '⏺, the mark before each of Claude Code\'s messages',
      );
      expect(
        prefersTextPresentation(0x23FA, '\u{FE0F}'),
        isFalse,
        reason: 'VS16 asks for the emoji',
      );
      expect(
        prefersTextPresentation(0x2B50, null),
        isFalse,
        reason: '⭐ is an emoji unless asked otherwise',
      );
      expect(
        prefersTextPresentation(0x2B50, '\u{FE0E}'),
        isTrue,
        reason: 'VS15 asks for text',
      );
      expect(
        prefersTextPresentation(0x25CF, null),
        isFalse,
        reason: '● has no emoji form: the usual fonts draw it',
      );
    },
  );

  test('the text form looks in the symbol fonts before the colour emoji', () {
    const style = TerminalStyle();
    final text = style.toTextStyle(textPresentation: true).fontFamilyFallback!;
    final emoji = text.indexOf('Apple Color Emoji');

    expect(emoji, greaterThan(0));
    expect(text.indexOf('Apple Symbols'), inInclusiveRange(0, emoji - 1));
    expect(text.indexOf('STIX Two Math'), inInclusiveRange(0, emoji - 1));
    expect(
      style.toTextStyle().fontFamilyFallback,
      style.fontFamilyFallback,
      reason: 'an emoji keeps the colour font where it was',
    );
  });

  group('lines drawn as they were kept', () {
    test(
        'a line holds its snapshot until a cell, a mark or an underline '
        'colour changes', () {
      final terminal = Terminal();
      terminal.write('abc');
      final line = terminal.buffer.lines[0];
      final kept = LineSnapshot.of(line);
      expect(kept.heldBy(line), isTrue);

      terminal.write('\x1b[1;2Hb');
      expect(kept.heldBy(line), isTrue, reason: 'the same letter again');

      terminal.write('\x1b[1;2Hx');
      expect(kept.heldBy(line), isFalse, reason: 'another letter');

      final plain = LineSnapshot.of(line);
      terminal.write('\x1b[1;4He\u0301');
      expect(plain.heldBy(line), isFalse, reason: 'a letter with a mark');

      final marked = LineSnapshot.of(line);
      terminal.write('\x1b[1;5H\x1b[4;58;5;1mu\x1b[0m');
      final underlined = LineSnapshot.of(line);
      expect(marked.heldBy(line), isFalse, reason: 'an underlined letter');
      terminal.write('\x1b[1;5H\x1b[4;58;5;2mu\x1b[0m');
      expect(
        underlined.heldBy(line),
        isFalse,
        reason: 'the same letter underlined in another colour',
      );
    });

    Future<RenderTerminal> show(
      WidgetTester tester,
      Terminal terminal, {
      Key? shot,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RepaintBoundary(key: shot, child: TerminalView(terminal)),
          ),
        ),
      );
      await tester.pump();
      return tester.allRenderObjects.whereType<RenderTerminal>().single;
    }

    Future<List<int>> picture(WidgetTester tester, GlobalKey shot) async {
      final boundary =
          shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final bytes = await tester.runAsync(() async {
        final image = await boundary.toImage();
        final data = await image.toByteData();
        image.dispose();
        return data!.buffer.asUint8List();
      });
      return bytes!;
    }

    const lines = 'one\r\n\x1b[41mtwo\x1b[0m\r\nthree\r\nfour';

    testWidgets('a change to one line draws that line alone again', (
      tester,
    ) async {
      final terminal = Terminal(platform: TerminalTargetPlatform.macos);
      terminal.write(lines);
      final render = await show(tester, terminal);
      final before = render.debugLinesDrawn;
      expect(before, greaterThan(0));

      terminal.write('\x1b[3;1HTHREE');
      await tester.pump();
      expect(
        render.debugLinesDrawn - before,
        2,
        reason: "the line's backgrounds and its words",
      );

      render.markNeedsPaint();
      await tester.pump();
      expect(render.debugLinesDrawn - before, 2, reason: 'nothing changed');
    });

    testWidgets('lines kept and drawn again look as lines drawn afresh', (
      tester,
    ) async {
      final kept = GlobalKey();
      final keeping = Terminal(platform: TerminalTargetPlatform.macos);
      keeping.write(lines);
      await show(tester, keeping, shot: kept);
      keeping.write('\x1b[2;1H\x1b[42mTWO\x1b[0m\x1b[4;1Hfour!\x1b[6;1H');
      await tester.pump();
      final changed = await picture(tester, kept);

      final fresh = GlobalKey();
      final afresh = Terminal(platform: TerminalTargetPlatform.macos);
      afresh.write(
        'one\r\n\x1b[42mTWO\x1b[0m\r\nthree\r\nfour!\x1b[6;1H',
      );
      await show(tester, afresh, shot: fresh);
      expect(await picture(tester, fresh), changed);
    });
  });
}
