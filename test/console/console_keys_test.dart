import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saqlume/console/console_keys.dart';
import 'package:saqlume/core/model/shortcut.dart';
import 'package:xterm2/xterm.dart';

/// The console's keys: the rule on its own, as the probe's `keys` cases had
/// it, and through xterm2's view, as `ConsoleKeysTests` in
/// `macos/RunnerTests/ConsoleTests.swift` pressed them on SwiftTerm's.
void main() {
  group('the rule', () {
    /// The key going down, or up, with [held] down; the rule reads the
    /// logical key only, so one physical key serves every case.
    ConsoleKeyOutcome decide(
      LogicalKeyboardKey key, {
      Set<LogicalKeyboardKey> held = const {},
      bool up = false,
      bool kitty = false,
      bool paste = false,
      bool reveal = false,
      bool find = false,
      bool commandC = false,
    }) => consoleKey(
      up
          ? KeyUpEvent(
              physicalKey: PhysicalKeyboardKey.keyA,
              logicalKey: key,
              timeStamp: Duration.zero,
            )
          : KeyDownEvent(
              physicalKey: PhysicalKeyboardKey.keyA,
              logicalKey: key,
              timeStamp: Duration.zero,
            ),
      kitty: kitty,
      held: held,
      paste: paste,
      reveal: reveal ? const Shortcut('r', alt: true, command: true) : null,
      find: find,
      commandC: commandC,
    );

    String? bytes(ConsoleKeyOutcome outcome) =>
        outcome is SendBytes ? outcome.bytes : null;

    const shift = LogicalKeyboardKey.shiftLeft;
    const control = LogicalKeyboardKey.controlLeft;
    const option = LogicalKeyboardKey.altLeft;
    const command = LogicalKeyboardKey.metaLeft;

    test('Shift-Return is ESC CR without kitty, xterm2 under it', () {
      expect(bytes(decide(LogicalKeyboardKey.enter, held: {shift})), '\x1b\r');
      expect(
        bytes(decide(LogicalKeyboardKey.numpadEnter, held: {shift})),
        '\x1b\r',
      );
      expect(
        bytes(
          decide(
            LogicalKeyboardKey.enter,
            held: {LogicalKeyboardKey.shiftRight},
          ),
        ),
        '\x1b\r',
        reason: 'either Shift',
      );
      expect(
        decide(LogicalKeyboardKey.enter, held: {shift}, kitty: true),
        isA<LeaveToTerminal>(),
      );
      expect(
        bytes(decide(LogicalKeyboardKey.enter, held: {shift}, up: true)),
        '',
      );
    });

    test('Return alone and with other modifiers is left to xterm2', () {
      expect(decide(LogicalKeyboardKey.enter), isA<LeaveToTerminal>());
      expect(
        decide(LogicalKeyboardKey.enter, held: {shift, option}),
        isA<LeaveToTerminal>(),
      );
    });

    test('Command-Left and Command-Right go to the ends of the line', () {
      expect(
        bytes(decide(LogicalKeyboardKey.arrowLeft, held: {command})),
        '\x01',
      );
      expect(
        bytes(decide(LogicalKeyboardKey.arrowRight, held: {command})),
        '\x05',
      );
      expect(
        bytes(
          decide(LogicalKeyboardKey.arrowLeft, held: {command}, kitty: true),
        ),
        '\x01',
      );
      expect(
        bytes(decide(LogicalKeyboardKey.arrowLeft, held: {command}, up: true)),
        '',
      );
      expect(
        decide(LogicalKeyboardKey.arrowLeft, held: {command, shift}),
        isA<LeaveToMenu>(),
      );
    });

    test('Command with C, V and A is xterm2 copy, paste and select-all', () {
      for (final key in [
        LogicalKeyboardKey.keyC,
        LogicalKeyboardKey.keyV,
        LogicalKeyboardKey.keyA,
      ]) {
        expect(decide(key, held: {command}), isA<LeaveToTerminal>());
        expect(
          decide(key, held: {command}, kitty: true),
          isA<LeaveToTerminal>(),
        );
      }
    });

    // «я отключил автокопирование в claude. копирование по Cmd-C не
    // работает, работает только по Ctrl-C. что не так?» (the owner,
    // 2026-11-27).
    test("Command-C is the program's where the console says it, xterm2 "
        'having nothing chosen', () {
      final c = LogicalKeyboardKey.keyC;
      expect(
        decide(c, held: {command}, kitty: true, commandC: true),
        isA<CommandToProgram>(),
      );
      expect(
        decide(c, held: {command}, kitty: true, commandC: true, up: true),
        isA<CommandToProgram>(),
        reason: 'its release follows',
      );
      expect(
        decide(c, held: {command}, commandC: true),
        isA<CommandToProgram>(),
        reason: 'whether the program reads it is the console\'s to say',
      );
      expect(
        decide(c, held: {command}, kitty: true),
        isA<LeaveToTerminal>(),
        reason: "xterm2's copy where the console has words chosen",
      );
      for (final more in [shift, option, control]) {
        expect(
          decide(c, held: {command, more}, kitty: true, commandC: true),
          isNot(isA<CommandToProgram>()),
        );
      }
      expect(
        decide(
          LogicalKeyboardKey.keyV,
          held: {command},
          kitty: true,
          commandC: true,
        ),
        isA<LeaveToTerminal>(),
      );
    });

    test("Command-V is the console's paste where it says one", () {
      expect(
        decide(LogicalKeyboardKey.keyV, held: {command}, paste: true),
        isA<PasteClipboard>(),
      );
      expect(
        decide(LogicalKeyboardKey.keyC, held: {command}, paste: true),
        isA<LeaveToTerminal>(),
      );
      expect(
        decide(LogicalKeyboardKey.keyV, held: {command, shift}, paste: true),
        isA<LeaveToMenu>(),
      );
    });

    test("Command-F is History's find where the console says so", () {
      expect(
        decide(LogicalKeyboardKey.keyF, held: {command}, find: true),
        isA<FindInHistory>(),
      );
      expect(
        decide(LogicalKeyboardKey.keyF, held: {command}),
        isA<LeaveToMenu>(),
      );
      expect(
        decide(LogicalKeyboardKey.keyF, held: {command, shift}, find: true),
        isA<LeaveToMenu>(),
      );
      expect(
        decide(LogicalKeyboardKey.keyF, find: true),
        isA<LeaveToTerminal>(),
      );
    });

    test('Option-Command-R is the Finder where the terminal says so', () {
      expect(
        decide(LogicalKeyboardKey.keyR, held: {command, option}, reveal: true),
        isA<RevealFolder>(),
      );
      expect(
        decide(LogicalKeyboardKey.keyR, held: {command, option}),
        isA<LeaveToMenu>(),
        reason: 'not in a console with no folder to show',
      );
      expect(
        decide(LogicalKeyboardKey.keyR, held: {command}, reveal: true),
        isA<LeaveToMenu>(),
      );
      expect(
        decide(
          LogicalKeyboardKey.keyR,
          held: {command, option, shift},
          reveal: true,
        ),
        isA<LeaveToMenu>(),
      );
      expect(
        decide(LogicalKeyboardKey.keyR, held: {option}, reveal: true),
        isA<LeaveToTerminal>(),
      );
    });

    test("the folder's shortcut is the one in force (task 564)", () {
      ConsoleKeyOutcome pressed(Shortcut? reveal, {bool linux = false}) =>
          consoleKey(
            const KeyDownEvent(
              physicalKey: PhysicalKeyboardKey.keyK,
              // A Russian layout's letter on Linux.
              logicalKey: LogicalKeyboardKey(0x043b),
              timeStamp: Duration.zero,
            ),
            kitty: false,
            held: linux ? {control, shift} : {command, option},
            reveal: reveal,
            linuxKeys: linux,
            linuxPaste: linux,
          );
      expect(
        pressed(const Shortcut('k', control: true, shift: true), linux: true),
        isA<RevealFolder>(),
        reason: 'by its place, as the menu',
      );
      expect(pressed(null, linux: true), isA<LeaveToTerminal>());
      const moved = Shortcut('f5', shift: true, command: true);
      ConsoleKeyOutcome mac(
        LogicalKeyboardKey key,
        Set<LogicalKeyboardKey> held,
        Shortcut? reveal,
      ) => consoleKey(
        KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.keyA,
          logicalKey: key,
          timeStamp: Duration.zero,
        ),
        kitty: false,
        held: held,
        reveal: reveal,
      );
      expect(
        mac(LogicalKeyboardKey.f5, {command, shift}, moved),
        isA<RevealFolder>(),
      );
      expect(
        mac(LogicalKeyboardKey.keyR, {command, option}, moved),
        isA<LeaveToMenu>(),
        reason: 'the one it had is the menu bar\'s to give away',
      );
      expect(
        mac(LogicalKeyboardKey.keyR, {command, option}, null),
        isA<LeaveToMenu>(),
      );
    });

    test('on Linux Control-Shift stands for Command over the terminal, and '
        'Control-Alt-Shift-R for Option-Command-R (task 111)', () {
      ConsoleKeyOutcome linux(
        LogicalKeyboardKey key,
        Set<LogicalKeyboardKey> held, {
        bool linuxKeys = true,
      }) => consoleKey(
        KeyDownEvent(
          physicalKey: key == LogicalKeyboardKey.keyR
              ? PhysicalKeyboardKey.keyR
              : PhysicalKeyboardKey.keyA,
          logicalKey: key,
          timeStamp: Duration.zero,
        ),
        kitty: false,
        held: held,
        history: true,
        reveal: linuxKeys
            ? const Shortcut('r', control: true, alt: true, shift: true)
            : const Shortcut('r', alt: true, command: true),
        find: true,
        linuxKeys: linuxKeys,
      );

      expect(
        linux(LogicalKeyboardKey.arrowUp, {control, shift}),
        isA<SearchHistory>().having((it) => it.upward, 'upward', isTrue),
      );
      expect(
        linux(LogicalKeyboardKey.arrowDown, {control, shift}),
        isA<SearchHistory>().having((it) => it.upward, 'upward', isFalse),
      );
      expect(
        linux(LogicalKeyboardKey.keyR, {control, shift, option}),
        isA<RevealFolder>(),
      );
      expect(
        linux(LogicalKeyboardKey.keyF, {control, shift}),
        isA<FindInHistory>(),
      );
      // The terminal's own: Control alone, and Control-Alt-R.
      for (final (key, held) in [
        (LogicalKeyboardKey.arrowUp, {control}),
        (LogicalKeyboardKey.keyR, {control, option}),
        (LogicalKeyboardKey.keyF, {control}),
      ]) {
        expect(linux(key, held), isA<LeaveToTerminal>(), reason: '$key');
      }
      // Linux's keys are no Mac's.
      expect(
        linux(LogicalKeyboardKey.keyR, {
          control,
          shift,
          option,
        }, linuxKeys: false),
        isA<LeaveToTerminal>(),
      );
    });

    test(
      'every other Command chord belongs to the menu, with kitty or without',
      () {
        for (final key in [
          LogicalKeyboardKey.keyQ,
          LogicalKeyboardKey.keyW,
          LogicalKeyboardKey.comma,
          LogicalKeyboardKey.keyN,
          LogicalKeyboardKey.metaLeft,
        ]) {
          expect(decide(key, held: {command}), isA<LeaveToMenu>());
          expect(decide(key, held: {command}, kitty: true), isA<LeaveToMenu>());
        }
      },
    );

    /// By the time Command's release comes, Flutter no longer counts it held.
    test('Command itself belongs to the menu, going down and coming up', () {
      for (final key in [
        LogicalKeyboardKey.metaLeft,
        LogicalKeyboardKey.metaRight,
      ]) {
        expect(decide(key), isA<LeaveToMenu>());
        expect(decide(key, up: true), isA<LeaveToMenu>());
        expect(decide(key, up: true, kitty: true), isA<LeaveToMenu>());
      }
    });

    test('keys without Command are left to xterm2', () {
      expect(
        decide(LogicalKeyboardKey.keyZ, held: {control}),
        isA<LeaveToTerminal>(),
      );
      expect(
        decide(LogicalKeyboardKey.keyQ, held: {option}),
        isA<LeaveToTerminal>(),
      );
      expect(decide(LogicalKeyboardKey.escape), isA<LeaveToTerminal>());
      // xterm2's keytab says Option's arrows by words on macOS, as SwiftTerm
      // did: the console has nothing to add.
      expect(
        decide(LogicalKeyboardKey.arrowLeft, held: {option}),
        isA<LeaveToTerminal>(),
      );
      expect(
        decide(LogicalKeyboardKey.arrowRight, held: {option}, kitty: true),
        isA<LeaveToTerminal>(),
      );
    });
  });

  /// Control-Tab turns the window's centre to what it showed before, the
  /// owner's word of 2026-10-24, «нужно сделать переключение сессий по
  /// Ctrl-Tab»: a console is where the keys are most of the time, and it
  /// must not send the key to its program.
  test('Control-Tab is the window\'s, Shift with it a step back', () {
    final down = KeyDownEvent(
      physicalKey: PhysicalKeyboardKey.tab,
      logicalKey: LogicalKeyboardKey.tab,
      timeStamp: Duration.zero,
    );
    const control = LogicalKeyboardKey.controlLeft;
    const shift = LogicalKeyboardKey.shiftLeft;
    for (final kitty in [false, true]) {
      expect(
        consoleKey(down, kitty: kitty, held: {control}),
        isA<TurnCentre>().having((turn) => turn.back, 'back', isFalse),
      );
      expect(
        consoleKey(down, kitty: kitty, held: {control, shift}),
        isA<TurnCentre>().having((turn) => turn.back, 'back', isTrue),
      );
    }
    expect(consoleKey(down, kitty: false, held: {}), isA<LeaveToTerminal>());
    expect(
      consoleKey(
        down,
        kitty: false,
        held: {control, LogicalKeyboardKey.metaLeft},
      ),
      isA<LeaveToMenu>(),
    );
  });

  group('the keys in the console', () {
    const shift = LogicalKeyboardKey.shiftLeft;
    const command = LogicalKeyboardKey.metaLeft;
    const option = LogicalKeyboardKey.altLeft;
    final macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

    late List<String> sent;
    late Terminal terminal;

    /// xterm2's view with the console's keys said first; the program reads
    /// [sent], both what xterm2 writes and what the router sends.
    Future<void> console(WidgetTester tester) async {
      sent = [];
      terminal = Terminal(
        platform: TerminalTargetPlatform.macos,
        onOutput: sent.add,
      );
      final router = ConsoleKeyRouter(
        kitty: () => terminal.kittyKeyboardMode != 0,
        send: sent.add,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TerminalView(
              terminal,
              autofocus: true,
              onKeyEvent: router.onKeyEvent,
            ),
          ),
        ),
      );
      await tester.pump();
    }

    String take() {
      final all = sent.join();
      sent.clear();
      return all;
    }

    /// Presses [key] with [held] down; says whether anything in Flutter
    /// handled the press.
    Future<bool> chord(
      WidgetTester tester,
      List<LogicalKeyboardKey> held,
      LogicalKeyboardKey key, {
      String? character,
    }) async {
      for (final modifier in held) {
        await tester.sendKeyDownEvent(modifier, platform: 'macos');
      }
      final handled = await tester.sendKeyDownEvent(
        key,
        platform: 'macos',
        character: character,
      );
      await tester.sendKeyUpEvent(key, platform: 'macos');
      for (final modifier in held.reversed) {
        await tester.sendKeyUpEvent(modifier, platform: 'macos');
      }
      await tester.pump();
      return handled;
    }

    /// ESC CR, what Claude Code's `/terminal-setup` makes VS Code, Zed and
    /// Alacritty send for Shift-Enter.
    testWidgets('Shift-Return is a new line', (tester) async {
      await console(tester);

      await chord(tester, [shift], LogicalKeyboardKey.enter);
      expect(take(), '\x1b\r');
      await chord(tester, [shift], LogicalKeyboardKey.numpadEnter);
      expect(take(), '\x1b\r', reason: "the keypad's Enter");
    }, variant: macOS);

    testWidgets('Return alone sends the line', (tester) async {
      await console(tester);

      await chord(tester, [], LogicalKeyboardKey.enter);
      expect(take(), '\r');
      await chord(tester, [], LogicalKeyboardKey.numpadEnter);
      expect(take(), '\r', reason: "the keypad's Enter");
    }, variant: macOS);

    /// Under the kitty keyboard protocol xterm2 says Shift itself, and the
    /// program that asked for the protocol reads it.
    testWidgets('under the kitty protocol Shift-Return is left to xterm2', (
      tester,
    ) async {
      await console(tester);
      terminal.write('\x1b[>1u');
      take();

      await chord(tester, [shift], LogicalKeyboardKey.enter);
      final said = take();
      expect(said, contains('\x1b[13;2u'));
      expect(said, isNot(contains('\x1b\r')));
    }, variant: macOS);

    /// Control-A and Control-E, the start and the end of the line in Claude
    /// Code's prompt, as iTerm2's «Natural Text Editing» sends them.
    testWidgets('Command arrows go to the ends of the line', (tester) async {
      await console(tester);

      await chord(tester, [command], LogicalKeyboardKey.arrowLeft);
      await chord(tester, [command], LogicalKeyboardKey.arrowRight);
      expect(take(), '\x01\x05');
      terminal.write('\x1b[>1u');
      await chord(tester, [command], LogicalKeyboardKey.arrowLeft);
      expect(take(), '\x01', reason: 'under kitty too');
    }, variant: macOS);

    testWidgets('Option arrows still go by words', (tester) async {
      await console(tester);

      await chord(tester, [option], LogicalKeyboardKey.arrowLeft);
      await chord(tester, [option], LogicalKeyboardKey.arrowRight);
      expect(take(), '\x1bb\x1bf');
    }, variant: macOS);

    testWidgets('an arrow alone moves one step', (tester) async {
      await console(tester);

      await chord(tester, [], LogicalKeyboardKey.arrowLeft);
      expect(take(), '\x1b[D');
    }, variant: macOS);

    testWidgets(
      'Command-Q reaches nobody in the console, with kitty or without',
      (tester) async {
        await console(tester);

        expect(
          await chord(
            tester,
            [command],
            LogicalKeyboardKey.keyQ,
            character: 'q',
          ),
          isFalse,
        );
        terminal.write('\x1b[>1u');
        expect(
          await chord(
            tester,
            [command],
            LogicalKeyboardKey.keyQ,
            character: 'q',
          ),
          isFalse,
        );
        expect(take(), '');
      },
      variant: macOS,
    );

    /// A console whose Command-C goes to its program with nothing chosen in
    /// xterm2, and what the clipboard was given.
    Future<(TerminalController, List<String>)> commandCRig(
      WidgetTester tester, {
      bool readsCsiU = false,
    }) async {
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
      sent = [];
      terminal = Terminal(
        platform: TerminalTargetPlatform.macos,
        onOutput: sent.add,
      );
      final controller = TerminalController();
      addTearDown(controller.dispose);
      final router = ConsoleKeyRouter(
        kitty: () => terminal.kittyKeyboardMode != 0,
        send: sent.add,
        chosen: () => controller.selection != null,
        commandC: (event) => tellCommandC(terminal, event),
        readsCsiU: readsCsiU,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TerminalView(
              terminal,
              controller: controller,
              autofocus: true,
              onKeyEvent: router.onKeyEvent,
            ),
          ),
        ),
      );
      await tester.pump();
      terminal.write('hello');
      return (controller, copied);
    }

    /// Claude Code chooses words with the mouse itself, out of xterm2's
    /// sight, and copies them on Command-C as Ghostty tells it: «я отключил
    /// автокопирование в claude. копирование по Cmd-C не работает,
    /// работает только по Ctrl-C. что не так?» (the owner, 2026-11-27).
    testWidgets("Command-C with nothing chosen in xterm2 is a shell's "
        "program's under kitty's protocol, and xterm2's copy with words "
        'chosen', (tester) async {
      final (controller, copied) = await commandCRig(tester);

      // Without the protocol: xterm2's copy, nothing chosen to copy.
      expect(await chord(tester, [command], LogicalKeyboardKey.keyC), isTrue);
      expect(take(), '');
      expect(copied, isEmpty);

      // Under it, with the flags Claude Code 2.1.332 asks for: the key
      // with Super.
      terminal.write('\x1b[>5u');
      take();
      await chord(tester, [command], LogicalKeyboardKey.keyC, character: 'c');
      expect(take(), '\x1b[99;9u');
      expect(copied, isEmpty);

      // With the protocol's event types its release follows its press.
      terminal.write('\x1b[>3u');
      take();
      await chord(tester, [command], LogicalKeyboardKey.keyC, character: 'c');
      expect(take(), '\x1b[99;9u\x1b[99;9:3u');

      // Words chosen in xterm2: its copy, the program hears no press.
      terminal.write('\x1b[>5u');
      controller.setSelection(
        terminal.buffer.createAnchor(0, 0),
        terminal.buffer.createAnchor(5, 0),
      );
      await chord(tester, [command], LogicalKeyboardKey.keyC, character: 'c');
      expect(take(), '');
      expect(copied, ['hello']);
    }, variant: macOS);

    /// Under `claude attach` Claude Code never asks for kitty's flags, and
    /// reads CSI u all the same: the owner's console said 0 for the flags
    /// on 2026-11-27, and Command-C still did nothing after the fix above.
    testWidgets("Command-C with nothing chosen in xterm2 is Claude Code's "
        "without kitty's protocol too, as the protocol says it", (
      tester,
    ) async {
      final (controller, copied) = await commandCRig(tester, readsCsiU: true);

      await chord(tester, [command], LogicalKeyboardKey.keyC, character: 'c');
      expect(take(), '\x1b[99;9u', reason: 'its press; no flags, no release');
      expect(copied, isEmpty);

      terminal.write('\x1b[>3u');
      take();
      await chord(tester, [command], LogicalKeyboardKey.keyC, character: 'c');
      expect(take(), '\x1b[99;9u\x1b[99;9:3u');

      terminal.write('\x1b[<u');
      controller.setSelection(
        terminal.buffer.createAnchor(0, 0),
        terminal.buffer.createAnchor(5, 0),
      );
      await chord(tester, [command], LogicalKeyboardKey.keyC, character: 'c');
      expect(take(), '');
      expect(copied, ['hello']);
    }, variant: macOS);

    /// Command let go first: W's release must follow its press to the menu,
    /// or under kitty's flag 2 the program hears a key go up it never saw go
    /// down.
    testWidgets('a key whose press went to the menu is let go there too', (
      tester,
    ) async {
      await console(tester);
      terminal.write('\x1b[>3u');
      take();

      await tester.sendKeyDownEvent(command, platform: 'macos');
      expect(
        await tester.sendKeyDownEvent(
          LogicalKeyboardKey.keyW,
          platform: 'macos',
          character: 'w',
        ),
        isFalse,
      );
      await tester.sendKeyUpEvent(command, platform: 'macos');
      expect(
        await tester.sendKeyUpEvent(LogicalKeyboardKey.keyW, platform: 'macos'),
        isFalse,
      );
      await tester.pump();
      expect(take(), '');
    }, variant: macOS);

    /// Command pressed while Q is down: Q's release is still the program's,
    /// which saw Q go down.
    testWidgets('a key whose press went to xterm2 is let go there too', (
      tester,
    ) async {
      await console(tester);
      terminal.write('\x1b[>3u');
      take();

      await tester.sendKeyDownEvent(
        LogicalKeyboardKey.keyQ,
        platform: 'macos',
        character: 'q',
      );
      // xterm2 5.5.0 leaves a key that only types its character to the
      // input method, which commits it.
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'q',
          selection: TextSelection.collapsed(offset: 1),
        ),
      );
      await tester.pump();
      expect(take(), 'q', reason: 'the press');
      await tester.sendKeyDownEvent(command, platform: 'macos');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyQ, platform: 'macos');
      await tester.sendKeyUpEvent(command, platform: 'macos');
      await tester.pump();
      expect(take(), endsWith(':3u'), reason: 'the release, as kitty says it');
    }, variant: macOS);

    testWidgets(
      'a held Shift-Return repeats the new line and lets go quietly',
      (tester) async {
        await console(tester);

        await tester.sendKeyDownEvent(shift, platform: 'macos');
        await tester.sendKeyDownEvent(
          LogicalKeyboardKey.enter,
          platform: 'macos',
        );
        await tester.sendKeyRepeatEvent(
          LogicalKeyboardKey.enter,
          platform: 'macos',
        );
        await tester.sendKeyUpEvent(
          LogicalKeyboardKey.enter,
          platform: 'macos',
        );
        await tester.sendKeyUpEvent(shift, platform: 'macos');
        await tester.pump();
        expect(take(), '\x1b\r\x1b\r');
      },
      variant: macOS,
    );

    testWidgets('Command-V still pastes, inside brackets', (tester) async {
      await console(tester);
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.getData') {
            return <String, Object?>{'text': 'pasted'};
          }
          return null;
        },
      );
      terminal.write('\x1b[?2004h');
      take();

      await chord(tester, [command], LogicalKeyboardKey.keyV, character: 'v');
      await tester.pump();
      expect(take(), '\x1b[200~pasted\x1b[201~');
    }, variant: macOS);
  });

  /// The console asks the window around it, which knows what to turn to;
  /// with no window around it the key is xterm2's, as it always was.
  testWidgets('Control-Tab in a console asks the window and sends nothing', (
    tester,
  ) async {
    final sent = <String>[];
    final asked = <bool>[];
    final terminal = Terminal(
      platform: TerminalTargetPlatform.macos,
      onOutput: sent.add,
    );
    final router = ConsoleKeyRouter(kitty: () => false, send: sent.add);
    Widget view() =>
        TerminalView(terminal, autofocus: true, onKeyEvent: router.onKeyEvent);
    Future<void> press({required bool shift}) async {
      await tester.sendKeyDownEvent(
        LogicalKeyboardKey.controlLeft,
        platform: 'macos',
      );
      if (shift) {
        await tester.sendKeyDownEvent(
          LogicalKeyboardKey.shiftLeft,
          platform: 'macos',
        );
      }
      await tester.sendKeyDownEvent(LogicalKeyboardKey.tab, platform: 'macos');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.tab, platform: 'macos');
      if (shift) {
        await tester.sendKeyUpEvent(
          LogicalKeyboardKey.shiftLeft,
          platform: 'macos',
        );
      }
      await tester.sendKeyUpEvent(
        LogicalKeyboardKey.controlLeft,
        platform: 'macos',
      );
      await tester.pump();
    }

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Actions(
            actions: {
              TurnCentreIntent: CallbackAction<TurnCentreIntent>(
                onInvoke: (intent) => asked.add(intent.back),
              ),
            },
            child: view(),
          ),
        ),
      ),
    );
    await tester.pump();
    await press(shift: false);
    await press(shift: true);
    expect(asked, [false, true]);
    expect(sent, isEmpty);

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: view())));
    await tester.pump();
    await press(shift: false);
    expect(asked, hasLength(2));
    expect(sent.join(), isNotEmpty, reason: 'xterm2 has the key');
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  /// The console asks the History drawer around it; with none around it the
  /// key is the menu bar's, and xterm2 does not have it either.
  testWidgets('Command-F in a console asks History and sends nothing', (
    tester,
  ) async {
    final sent = <String>[];
    var asked = 0;
    final terminal = Terminal(
      platform: TerminalTargetPlatform.macos,
      onOutput: sent.add,
    );
    final router = ConsoleKeyRouter(
      kitty: () => false,
      send: sent.add,
      finds: true,
    );
    Widget view() =>
        TerminalView(terminal, autofocus: true, onKeyEvent: router.onKeyEvent);
    Future<void> press() async {
      await tester.sendKeyDownEvent(
        LogicalKeyboardKey.metaLeft,
        platform: 'macos',
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyF, platform: 'macos');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyF, platform: 'macos');
      await tester.sendKeyUpEvent(
        LogicalKeyboardKey.metaLeft,
        platform: 'macos',
      );
      await tester.pump();
    }

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Actions(
            actions: {
              FindInHistoryIntent: CallbackAction<FindInHistoryIntent>(
                onInvoke: (_) => asked++,
              ),
            },
            child: view(),
          ),
        ),
      ),
    );
    await tester.pump();
    await press();
    expect(asked, 1);
    expect(sent, isEmpty);

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: view())));
    await tester.pump();
    await press();
    expect(asked, 1);
    expect(sent, isEmpty, reason: "the menu bar's");
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  group('the bottom terminal', () {
    const control = LogicalKeyboardKey.controlLeft;

    /// The physical backquote key — left of 1 on an ANSI keyboard, by the
    /// left Shift on an ISO one — which says «ё» in the Russian layout.
    KeyEvent backquote(LogicalKeyboardKey logical, {bool up = false}) => up
        ? KeyUpEvent(
            physicalKey: PhysicalKeyboardKey.backquote,
            logicalKey: logical,
            timeStamp: Duration.zero,
          )
        : KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.backquote,
            logicalKey: logical,
            timeStamp: Duration.zero,
          );

    test("Control-backquote is the terminal's again", () {
      for (final logical in [
        LogicalKeyboardKey.backquote,
        const LogicalKeyboardKey(0x0451),
      ]) {
        for (final kitty in [false, true]) {
          expect(
            consoleKey(backquote(logical), kitty: kitty, held: {control}),
            isA<LeaveToTerminal>(),
            reason: '$logical, kitty $kitty',
          );
        }
      }
    });

    /// Shift-Return at the shell's prompt runs the line, as Terminal.app
    /// does: zsh takes ESC CR for a new line in the line. A program the
    /// shell runs, `claude` say, still has its new line.
    test('Shift-Return at the prompt runs the line', () {
      const enter = KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.enter,
        logicalKey: LogicalKeyboardKey.enter,
        timeStamp: Duration.zero,
      );
      final shift = {LogicalKeyboardKey.shiftLeft};
      expect(
        (consoleKey(
          enter,
          kitty: false,
          held: shift,
          atPrompt: true,
        ) as SendBytes).bytes,
        '\r',
      );
      expect(
        (consoleKey(enter, kitty: false, held: shift) as SendBytes).bytes,
        '\x1b\r',
      );
      expect(
        consoleKey(enter, kitty: true, held: shift, atPrompt: true),
        isA<LeaveToTerminal>(),
        reason: 'a program that asked to be told Shift is told',
      );
    });

    testWidgets('the router asks whether the shell is at its prompt', (
      tester,
    ) async {
      final sent = <String>[];
      var atPrompt = true;
      final router = ConsoleKeyRouter(
        kitty: () => false,
        send: sent.add,
        atPrompt: () => atPrompt,
      );
      const enter = KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.enter,
        logicalKey: LogicalKeyboardKey.enter,
        timeStamp: Duration.zero,
      );
      const enterUp = KeyUpEvent(
        physicalKey: PhysicalKeyboardKey.enter,
        logicalKey: LogicalKeyboardKey.enter,
        timeStamp: Duration.zero,
      );
      final node = FocusNode();
      addTearDown(node.dispose);
      await tester.sendKeyDownEvent(
        LogicalKeyboardKey.shiftLeft,
        platform: 'macos',
      );

      router
        ..onKeyEvent(node, enter)
        ..onKeyEvent(node, enterUp);
      atPrompt = false;
      router
        ..onKeyEvent(node, enter)
        ..onKeyEvent(node, enterUp);
      await tester.sendKeyUpEvent(
        LogicalKeyboardKey.shiftLeft,
        platform: 'macos',
      );

      expect(sent, ['\r', '\x1b\r']);
    });

    testWidgets('the router shows the folder once for a press', (tester) async {
      var reveals = 0;
      final router = ConsoleKeyRouter(
        kitty: () => false,
        send: (_) {},
        reveal: () => reveals += 1,
        revealKeys: () => WindowAction.revealFolder.byDefault,
      );
      const r = KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.keyR,
        logicalKey: LogicalKeyboardKey.keyR,
        timeStamp: Duration.zero,
      );
      const rRepeat = KeyRepeatEvent(
        physicalKey: PhysicalKeyboardKey.keyR,
        logicalKey: LogicalKeyboardKey.keyR,
        timeStamp: Duration.zero,
      );
      const rUp = KeyUpEvent(
        physicalKey: PhysicalKeyboardKey.keyR,
        logicalKey: LogicalKeyboardKey.keyR,
        timeStamp: Duration.zero,
      );
      final node = FocusNode();
      addTearDown(node.dispose);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);

      final results = [
        router.onKeyEvent(node, r),
        router.onKeyEvent(node, rRepeat),
        router.onKeyEvent(node, rUp),
      ];
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);

      expect(reveals, 1);
      expect(results, everyElement(KeyEventResult.handled));
    });

    test("Command-J is the menu's", () {
      const j = KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.keyJ,
        logicalKey: LogicalKeyboardKey.keyJ,
        timeStamp: Duration.zero,
      );
      for (final kitty in [false, true]) {
        expect(
          consoleKey(j, kitty: kitty, held: {LogicalKeyboardKey.metaLeft}),
          isA<LeaveToMenu>(),
          reason: 'kitty $kitty',
        );
      }
    });

    const command = LogicalKeyboardKey.metaLeft;

    KeyEvent up({bool released = false}) => released
        ? const KeyUpEvent(
            physicalKey: PhysicalKeyboardKey.arrowUp,
            logicalKey: LogicalKeyboardKey.arrowUp,
            timeStamp: Duration.zero,
          )
        : const KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.arrowUp,
            logicalKey: LogicalKeyboardKey.arrowUp,
            timeStamp: Duration.zero,
          );

    test('Command-Down opens the search too, under the line', () {
      const down = KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.arrowDown,
        logicalKey: LogicalKeyboardKey.arrowDown,
        timeStamp: Duration.zero,
      );
      for (final kitty in [false, true]) {
        expect(
          consoleKey(down, kitty: kitty, held: {command}, history: true),
          isA<SearchHistory>().having((s) => s.upward, 'upward', isFalse),
          reason: 'kitty $kitty',
        );
      }
      expect(
        consoleKey(down, kitty: false, held: {command}),
        isA<LeaveToMenu>(),
        reason: 'the console has no search',
      );
    });

    test("Command-Up is the bottom terminal's search", () {
      for (final kitty in [false, true]) {
        expect(
          consoleKey(up(), kitty: kitty, held: {command}, history: true),
          isA<SearchHistory>().having((s) => s.upward, 'upward', isTrue),
          reason: 'kitty $kitty',
        );
      }
      expect(
        consoleKey(up(), kitty: false, held: {command}),
        isA<LeaveToMenu>(),
        reason: 'the console has no search',
      );
      expect(
        consoleKey(
          up(),
          kitty: false,
          held: {command, LogicalKeyboardKey.shiftLeft},
          history: true,
        ),
        isA<LeaveToMenu>(),
        reason: 'Command-Shift-Up is not it',
      );
      expect(
        consoleKey(up(), kitty: false, held: const {}, history: true),
        isA<LeaveToTerminal>(),
        reason: "Up alone is the shell's",
      );
    });

    test("Control-R is the shell's own search", () {
      const r = KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.keyR,
        logicalKey: LogicalKeyboardKey.keyR,
        timeStamp: Duration.zero,
      );
      expect(
        consoleKey(r, kitty: false, held: {control}, history: true),
        isA<LeaveToTerminal>(),
      );
    });

    testWidgets('the router asks the search, and the menu bar has the key '
        'when it declines', (tester) async {
      final sent = <String>[];
      var take = false;
      var asked = 0;
      final arrows = <bool>[];
      final router = ConsoleKeyRouter(
        kitty: () => false,
        send: sent.add,
        search: (up) {
          asked++;
          arrows.add(up);
          return take;
        },
      );
      final node = FocusNode();
      addTearDown(node.dispose);

      expect(
        _withCommand(() => router.onKeyEvent(node, up())),
        KeyEventResult.skipRemainingHandlers,
        reason: "declined: the menu bar's, as before",
      );
      expect(
        router.onKeyEvent(node, up(released: true)),
        KeyEventResult.skipRemainingHandlers,
      );
      take = true;
      expect(
        _withCommand(() => router.onKeyEvent(node, up())),
        KeyEventResult.handled,
      );
      expect(
        router.onKeyEvent(node, up(released: true)),
        KeyEventResult.handled,
        reason: 'its release is the search too',
      );
      expect(arrows, [true, true], reason: 'Command-Up, asked twice');
      expect(asked, 2, reason: 'a release is never asked');
      expect(sent, isEmpty);
    });

    test('the step is the table of the spec', () {
      expect(bottomStep(open: false, focused: false), BottomStep.openAndFocus);
      expect(bottomStep(open: false, focused: true), BottomStep.openAndFocus);
      expect(bottomStep(open: true, focused: false), BottomStep.focus);
      expect(bottomStep(open: true, focused: true), BottomStep.hide);
    });
  });
}

/// [body] with Command held down, as the keyboard says it.
T _withCommand<T>(T Function() body) {
  HardwareKeyboard.instance.handleKeyEvent(
    const KeyDownEvent(
      physicalKey: PhysicalKeyboardKey.metaLeft,
      logicalKey: LogicalKeyboardKey.metaLeft,
      timeStamp: Duration.zero,
    ),
  );
  try {
    return body();
  } finally {
    HardwareKeyboard.instance.handleKeyEvent(
      const KeyUpEvent(
        physicalKey: PhysicalKeyboardKey.metaLeft,
        logicalKey: LogicalKeyboardKey.metaLeft,
        timeStamp: Duration.zero,
      ),
    );
  }
}
