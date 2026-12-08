import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm2/xterm.dart';

// Saqlume: the keys Claude Code's console depends on (F1, F2, F9), pressed
// through the view the way a Mac keyboard presses them.

final _macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

const _shift = LogicalKeyboardKey.shiftLeft;
const _control = LogicalKeyboardKey.controlLeft;

class _Rig {
  final sent = <String>[];

  late final terminal = Terminal(
    platform: TerminalTargetPlatform.macos,
    onOutput: sent.add,
  );

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TerminalView(terminal, autofocus: true),
        ),
      ),
    );
    await tester.pump();
  }

  /// Everything the program was sent since the last call.
  String take() {
    final all = sent.join();
    sent.clear();
    return all;
  }
}

/// Presses [key] with [held] down, then lets everything go.
Future<void> _chord(
  WidgetTester tester,
  List<LogicalKeyboardKey> held,
  LogicalKeyboardKey key, {
  String? character,
}) async {
  for (final modifier in held) {
    await tester.sendKeyDownEvent(modifier, platform: 'macos');
  }
  await tester.sendKeyDownEvent(key, platform: 'macos', character: character);
  await tester.sendKeyUpEvent(key, platform: 'macos');
  for (final modifier in held.reversed) {
    await tester.sendKeyUpEvent(modifier, platform: 'macos');
  }
  await tester.pump();
}

/// The input method commits [text], as it does for a key that only types
/// its character (xterm2 5.5.0).
Future<void> _commit(WidgetTester tester, String text) async {
  tester.testTextInput.updateEditingValue(
    TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    ),
  );
  await tester.pump();
}

void main() {
  group('kitty keyboard protocol without flag 2', () {
    testWidgets('Shift-Return is CSI 13;2u under kitty flag 1', (tester) async {
      final rig = _Rig();
      await rig.pump(tester);
      rig.terminal.write('\x1b[>1u');
      rig.take();

      await _chord(tester, [_shift], LogicalKeyboardKey.enter);

      expect(rig.take(), '\x1b[13;2u');
    }, variant: _macOS);

    testWidgets('under kitty flag 1 a lone Shift is not told', (tester) async {
      final rig = _Rig();
      await rig.pump(tester);
      rig.terminal.write('\x1b[>1u');
      rig.take();

      await tester.sendKeyDownEvent(_shift, platform: 'macos');
      await tester.sendKeyUpEvent(_shift, platform: 'macos');
      await tester.pump();

      expect(rig.take(), '');
    }, variant: _macOS);

    testWidgets('under kitty flag 1 Control-C is told once', (tester) async {
      final rig = _Rig();
      await rig.pump(tester);
      rig.terminal.write('\x1b[>1u');
      rig.take();

      await _chord(tester, [_control], LogicalKeyboardKey.keyC, character: 'c');

      expect(rig.take(), '\x1b[99;5u');
    }, variant: _macOS);

    testWidgets('under kitty flag 1 Escape is told once', (tester) async {
      final rig = _Rig();
      await rig.pump(tester);
      rig.terminal.write('\x1b[>1u');
      rig.take();

      await _chord(tester, [], LogicalKeyboardKey.escape);

      expect(rig.take(), '\x1b[27u');
    }, variant: _macOS);
  });

  group('modifyOtherKeys 2', () {
    testWidgets('a plain letter is the letter', (tester) async {
      final rig = _Rig();
      await rig.pump(tester);
      rig.terminal.write('\x1b[>4;2m');
      rig.take();

      await _chord(tester, [], LogicalKeyboardKey.keyA, character: 'a');
      expect(rig.take(), '', reason: 'the key is left to the input method');
      await _commit(tester, 'a');

      expect(rig.take(), 'a');
    }, variant: _macOS);

    testWidgets('Shift-A is the capital letter', (tester) async {
      final rig = _Rig();
      await rig.pump(tester);
      rig.terminal.write('\x1b[>4;2m');
      rig.take();

      await _chord(tester, [_shift], LogicalKeyboardKey.keyA, character: 'A');
      expect(rig.take(), '', reason: 'the key is left to the input method');
      await _commit(tester, 'A');

      expect(rig.take(), 'A');
    }, variant: _macOS);

    testWidgets('kitty flags put modifyOtherKeys aside', (tester) async {
      final rig = _Rig();
      await rig.pump(tester);
      // Flag 4 alone leaves every key to the legacy encodings.
      rig.terminal.write('\x1b[>4;2m\x1b[>4u');
      rig.take();

      await _chord(tester, [_control], LogicalKeyboardKey.keyA, character: 'a');

      expect(rig.take(), '\x01');
    }, variant: _macOS);
  });
}
