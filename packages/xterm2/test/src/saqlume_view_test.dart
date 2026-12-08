import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm2/xterm.dart';

// Saqlume: what the view tells the program and what it keeps from it (F3, F4,
// F11), as Claude Code's console sees it on a Mac.

final _macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

/// A theme equal to [theme] colour for colour, but a new object.
TerminalTheme _copyOf(TerminalTheme theme) {
  return TerminalTheme(
    cursor: theme.cursor,
    selection: theme.selection,
    foreground: theme.foreground,
    background: theme.background,
    black: theme.black,
    white: theme.white,
    red: theme.red,
    green: theme.green,
    yellow: theme.yellow,
    blue: theme.blue,
    magenta: theme.magenta,
    cyan: theme.cyan,
    brightBlack: theme.brightBlack,
    brightRed: theme.brightRed,
    brightGreen: theme.brightGreen,
    brightYellow: theme.brightYellow,
    brightBlue: theme.brightBlue,
    brightMagenta: theme.brightMagenta,
    brightCyan: theme.brightCyan,
    brightWhite: theme.brightWhite,
    searchHitBackground: theme.searchHitBackground,
    searchHitBackgroundCurrent: theme.searchHitBackgroundCurrent,
    searchHitForeground: theme.searchHitForeground,
  );
}

void main() {
  testWidgets(
    'a Command-click on a link opens it and tells the program nothing',
    (tester) async {
      final sent = <String>[];
      final links = <String>[];
      final terminal = Terminal(
        platform: TerminalTargetPlatform.macos,
        onOutput: sent.add,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TerminalView(
              terminal,
              autofocus: true,
              onHyperlinkTap: links.add,
            ),
          ),
        ),
      );
      await tester.pump();
      terminal.write(
        '\x1b[?1000h\x1b[?1006h'
        '\x1b]8;;https://example.com/a\x1b\\link\x1b]8;;\x1b\\',
      );
      sent.clear();
      final cell =
          tester.getTopLeft(find.byType(TerminalView)) + const Offset(4, 6);

      await tester.tapAt(cell, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        sent.join(),
        contains('\x1b[<0;1;1M'),
        reason: 'reporting is on: a plain click is told',
      );
      sent.clear();

      await tester.sendKeyDownEvent(
        LogicalKeyboardKey.metaLeft,
        platform: 'macos',
      );
      await tester.tapAt(cell, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.sendKeyUpEvent(
        LogicalKeyboardKey.metaLeft,
        platform: 'macos',
      );

      expect(links, ['https://example.com/a']);
      expect(
        sent.join(),
        '',
        reason: 'the program hears nothing of a Command-click',
      );
    },
    variant: _macOS,
  );

  // F3: the console opens a path Claude Code prints in plain text from
  // onTapUp, so a Command-click beside an OSC 8 link is the host's too.
  testWidgets(
    'a Command-click on plain text reaches onTapUp and tells the program '
    'nothing',
    (tester) async {
      final sent = <String>[];
      final taps = <CellOffset>[];
      final terminal = Terminal(
        platform: TerminalTargetPlatform.macos,
        onOutput: sent.add,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TerminalView(
              terminal,
              autofocus: true,
              onHyperlinkTap: (_) {},
              onTapUp: (_, cell) => taps.add(cell),
            ),
          ),
        ),
      );
      await tester.pump();
      terminal.write(
        '\x1b[?1000h\x1b[?1006h'
        '\x1b]8;;https://example.com/a\x1b\\link\x1b]8;;\x1b\\ docs/a.md',
      );
      sent.clear();
      final state = tester.state<TerminalViewState>(find.byType(TerminalView));
      final cell = state.renderTerminal.cellSize;
      final plainText = state.renderTerminal.localToGlobal(
        Offset(cell.width * 7.5, cell.height * 0.5),
      );

      await tester.sendKeyDownEvent(
        LogicalKeyboardKey.metaLeft,
        platform: 'macos',
      );
      await tester.tapAt(plainText, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.sendKeyUpEvent(
        LogicalKeyboardKey.metaLeft,
        platform: 'macos',
      );

      expect(taps, [const CellOffset(7, 0)]);
      expect(sent.join(), '', reason: 'the program hears nothing of it');
    },
    variant: _macOS,
  );

  // «если я в консоли навёлся на ссылку, потом нажал Cmd и ушёл со ссылки,
  // то подчёркивание продолжает гореть» (the owner, 2026-11-13): Claude Code
  // lets its line under the link go on the move off it.
  testWidgets('a move with Command held is told, a drag is not', (
    tester,
  ) async {
    final sent = <String>[];
    final terminal = Terminal(
      platform: TerminalTargetPlatform.macos,
      onOutput: sent.add,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TerminalView(
            terminal,
            autofocus: true,
            // As the console's: it opens links, and all the mouse goes to
            // the program.
            onHyperlinkTap: (_) {},
            controller: TerminalController(
              pointerInputs: const PointerInputs.all(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    terminal.write(
      '\x1b[?1003h\x1b[?1006h'
      '\x1b]8;;https://example.com/a\x1b\\link\x1b]8;;\x1b\\',
    );
    final origin = tester.getTopLeft(find.byType(TerminalView));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: origin + const Offset(4, 6));
    await tester.pump();
    await tester.sendKeyDownEvent(
      LogicalKeyboardKey.metaLeft,
      platform: 'macos',
    );
    sent.clear();

    await mouse.moveTo(origin + const Offset(204, 46));
    await tester.pump();
    expect(sent.join(), contains('\x1b[<35;'), reason: 'off the link');
    sent.clear();

    await mouse.down(origin + const Offset(204, 46));
    await mouse.moveTo(origin + const Offset(244, 46));
    await mouse.up();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.sendKeyUpEvent(
      LogicalKeyboardKey.metaLeft,
      platform: 'macos',
    );
    expect(sent.join(), '', reason: 'a Command-drag is the host\'s');
  }, variant: _macOS);

  testWidgets(
    'a rebuild with an equal theme tells the program nothing, '
    'and another theme still does',
    (tester) async {
      final sent = <String>[];
      final terminal = Terminal(
        platform: TerminalTargetPlatform.macos,
        onOutput: sent.add,
        onColorSchemeQuery: () => TerminalColorScheme.dark,
      );
      Future<void> pumpWith(TerminalTheme theme) {
        return tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: TerminalView(terminal, theme: theme)),
          ),
        );
      }

      final first = _copyOf(TerminalThemes.defaultTheme);
      final second = _copyOf(TerminalThemes.defaultTheme);
      expect(identical(first, second), isFalse);
      await pumpWith(first);
      terminal.write('\x1b[?2031h');
      sent.clear();

      await pumpWith(second);
      expect(sent, isEmpty);

      await pumpWith(TerminalThemes.whiteOnBlack);
      expect(sent, ['\x1b[?997;1n']);
    },
    variant: _macOS,
  );

  testWidgets('a Command-C copy keeps the spaces a cursor move drew', (
    tester,
  ) async {
    final terminal = Terminal(platform: TerminalTargetPlatform.macos);
    final controller = TerminalController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TerminalView(terminal, controller: controller, autofocus: true),
        ),
      ),
    );
    await tester.pump();
    String? copied;
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map<Object?, Object?>)['text'] as String?;
        }
        return null;
      },
    );
    // "Yes, I trust" with its spaces drawn as cursor moves (CSI C).
    terminal.write('Yes,\x1b[CI\x1b[Ctrust');
    controller.setSelection(
      terminal.buffer.createAnchor(0, 0),
      terminal.buffer.createAnchor(12, 0),
    );

    await tester.sendKeyDownEvent(
      LogicalKeyboardKey.metaLeft,
      platform: 'macos',
    );
    await tester.sendKeyDownEvent(
      LogicalKeyboardKey.keyC,
      platform: 'macos',
      character: 'c',
    );
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyC, platform: 'macos');
    await tester.sendKeyUpEvent(
      LogicalKeyboardKey.metaLeft,
      platform: 'macos',
    );
    await tester.pump();

    expect(copied, 'Yes, I trust');
  }, variant: _macOS);

  group('a press the app takes', () {
    Future<(Terminal, TerminalController, List<String>, Offset)> view(
      WidgetTester tester,
      TerminalPress press, {
      List<CellOffset>? taps,
    }) async {
      final sent = <String>[];
      final terminal = Terminal(
        platform: TerminalTargetPlatform.macos,
        onOutput: sent.add,
      );
      final controller = TerminalController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TerminalView(
              terminal,
              controller: controller,
              autofocus: true,
              press: press,
              onTapUp: (_, cell) => taps?.add(cell),
            ),
          ),
        ),
      );
      await tester.pump();
      terminal.write('hello world, a line to drag over');
      return (
        terminal,
        controller,
        sent,
        tester.getTopLeft(find.byType(TerminalView)) + const Offset(4, 6),
      );
    }

    testWidgets('neither selects nor tells the program, and hears it all', (
      tester,
    ) async {
      final press = _Press(take: true);
      final taps = <CellOffset>[];
      final (terminal, controller, sent, at) = await view(
        tester,
        press,
        taps: taps,
      );
      terminal.write('\x1b[?1000h\x1b[?1002h\x1b[?1006h');
      sent.clear();

      final mouse = await tester.startGesture(
        at,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await mouse.moveTo(at + const Offset(120, 0));
      await tester.pump();
      await mouse.up();
      await tester.pump(const Duration(milliseconds: 500));

      expect(press.heard.first, 'down 0,0');
      expect(press.heard.where((e) => e.startsWith('move')), isNotEmpty);
      expect(press.heard.last, startsWith('up '));
      expect(controller.selection, isNull);
      expect(sent.join(), '', reason: 'the program hears nothing of it');
      expect(taps, isEmpty, reason: 'no tap is told for a press taken');

      // A click taken is no tap either, and selects no word on a second.
      await tester.tapAt(at, kind: PointerDeviceKind.mouse);
      await tester.tapAt(at, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 500));
      expect(controller.selection, isNull);
      expect(taps, isEmpty);
    }, variant: _macOS);

    testWidgets('one it lets go selects as before', (tester) async {
      final press = _Press(take: false);
      final (_, controller, _, at) = await view(tester, press);

      final mouse = await tester.startGesture(
        at,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await mouse.moveTo(at + const Offset(120, 0));
      await tester.pump();
      await mouse.up();
      await tester.pump(const Duration(milliseconds: 500));

      expect(press.heard.first, 'down 0,0');
      expect(press.heard.skip(1), everyElement(startsWith('move ')));
      expect(controller.selection, isNotNull);
    }, variant: _macOS);

    testWidgets(
        'one it lets go and takes on a move is let go by the program '
        'and selects no more', (tester) async {
      final press = _Press(take: false, takeAt: 6);
      final (terminal, controller, sent, at) = await view(tester, press);
      terminal.write('\x1b[?1000h\x1b[?1002h\x1b[?1006h');
      sent.clear();

      final mouse = await tester.startGesture(
        at,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      for (var x = 1; x <= 10; x++) {
        await mouse.moveTo(at + Offset(x * 10.0, 0));
        await tester.pump();
      }
      await mouse.up();
      await tester.pump(const Duration(milliseconds: 500));

      expect(press.heard.first, 'down 0,0');
      expect(press.heard.last, startsWith('up '));
      // The press and its drag up to the take, then its release there.
      final told = sent.join();
      expect(told, startsWith('\x1b[<0;1;1M'));
      expect(told, endsWith('m'));
      expect(RegExp(r'm').allMatches(told), hasLength(1));
      final before = sent.length;
      expect(controller.selection, isNull);
      // Nothing after the release: the rest of the drag is the app's.
      await tester.pump();
      expect(sent.length, before);
    }, variant: _macOS);

    testWidgets('one it lets go is heard where it says', (tester) async {
      final press = _Press(take: false, heardFrom: 3);
      final (terminal, controller, sent, at) = await view(tester, press);
      controller.setPointerInputs(const PointerInputs.all());
      terminal.write('\x1b[?1000h\x1b[?1002h\x1b[?1006h');
      sent.clear();

      final mouse = await tester.startGesture(
        at,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      for (var x = 1; x <= 10; x++) {
        await mouse.moveTo(at + Offset(x * 10.0, 0));
        await tester.pump();
      }
      await mouse.up();
      await tester.pump(const Duration(milliseconds: 500));

      final told = sent.join();
      expect(told, startsWith('\x1b[<0;1;1M'));
      expect(told, contains('\x1b[<32;2;1M'), reason: 'where it is');
      expect(told, contains('\x1b[<32;21;1M'), reason: 'where it says');
      expect(told, isNot(contains('\x1b[<32;5;1M')));
      expect(told, endsWith('\x1b[<0;21;1m'), reason: 'let go there');
    }, variant: _macOS);
  });

  // Saqlume: the owner's question of 2026-11-11, «можем сделать правой
  // кнопкой на файлах открывать меню».
  testWidgets('a right press the app takes reaches no program', (
    tester,
  ) async {
    final sent = <String>[];
    final terminal = Terminal(
      platform: TerminalTargetPlatform.macos,
      onOutput: sent.add,
    );
    final asked = <(CellOffset, Offset)>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TerminalView(
            terminal,
            autofocus: true,
            onContextPress: (cell, position) {
              asked.add((cell, position));
              return cell.x < 5;
            },
          ),
        ),
      ),
    );
    await tester.pump();
    terminal.write('docs/a.md and more\x1b[?1000h\x1b[?1006h');
    sent.clear();
    final origin = tester.getTopLeft(find.byType(TerminalView));

    final at = origin + const Offset(4, 6);
    await tester.tapAt(
      at,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(asked.single, (const CellOffset(0, 0), at));
    expect(sent.join(), '', reason: 'taken, the program hears nothing');

    await tester.tapAt(
      origin + const Offset(120, 6),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(asked, hasLength(2));
    expect(sent.join(), startsWith('\x1b[<2;'), reason: 'let go, it does');
  }, variant: _macOS);

  testWidgets('an OSC 52 query gets no clipboard back', (tester) async {
    final sent = <String>[];
    final terminal = Terminal(
      platform: TerminalTargetPlatform.macos,
      onOutput: sent.add,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: TerminalView(terminal, autofocus: true)),
      ),
    );
    await tester.pump();
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.getData'
          ? <String, Object?>{'text': 'secret'}
          : null,
    );

    terminal.write('\x1b]52;c;?\x07');
    await tester.pump(const Duration(milliseconds: 100));

    expect(sent.join(), isNot(contains('c2VjcmV0')));
    expect(terminal.onClipboardQuery, isNull);
  }, variant: _macOS);
}

/// A press handler that takes every press or none, and writes down what it
/// hears.
final class _Press implements TerminalPress {
  _Press({required this.take, this.takeAt, this.heardFrom});

  final bool take;

  /// The column a move takes a press let go at; null takes none.
  final int? takeAt;

  /// The column from which the program hears the pointer at column 20.
  final int? heardFrom;
  final heard = <String>[];

  @override
  bool down(CellOffset cell) {
    heard.add('down ${cell.x},${cell.y}');
    return take;
  }

  @override
  bool move(CellOffset cell) {
    heard.add('move ${cell.x},${cell.y}');
    final at = takeAt;
    return at != null && cell.x >= at;
  }

  @override
  CellOffset heardAt(CellOffset cell) {
    final from = heardFrom;
    return from != null && cell.x >= from ? CellOffset(20, cell.y) : cell;
  }

  @override
  void up(CellOffset cell) => heard.add('up ${cell.x},${cell.y}');

  @override
  void cancel() => heard.add('cancel');
}
