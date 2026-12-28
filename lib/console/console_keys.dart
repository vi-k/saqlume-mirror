import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:xterm2/xterm.dart';

import '../app/action_log.dart';
import '../core/model/shortcut.dart';
import '../core/platform/platform_keys.dart';

/// Where one key of the console goes.
sealed class ConsoleKeyOutcome {
  const ConsoleKeyOutcome();
}

/// Our bytes go to the pty instead of xterm2's.
final class SendBytes extends ConsoleKeyOutcome {
  const SendBytes(this.bytes);
  final String bytes;
}

/// The key belongs to the menu bar; Flutter must not swallow it.
final class LeaveToMenu extends ConsoleKeyOutcome {
  const LeaveToMenu();
}

/// xterm2 encodes the key itself.
final class LeaveToTerminal extends ConsoleKeyOutcome {
  const LeaveToTerminal();
}

/// Command-Up or Command-Down in the bottom terminal: the project's history,
/// when the shell is at its prompt to take a line from it.
final class SearchHistory extends ConsoleKeyOutcome {
  const SearchHistory({required this.upward});

  /// Command-Up: the list stands over the cursor's row where it fits, and
  /// Command-Down under it. The owner's word of 2026-10-23, «Cmd-вверх -
  /// вверху, Cmd-вниз - внизу. но если не помещается, то размещать с другой
  /// стороны». See `placeHistory` in history_list.dart.
  final bool upward;
}

/// Option-Command-R in a terminal, or what the settings file has for it: the
/// folder its shell stands in, in the Finder. The owner's word of 2026-10-22: «выбрать сочетание клавиш
/// и показать его в начальной подсказке».
final class RevealFolder extends ConsoleKeyOutcome {
  const RevealFolder();
}

/// Command-V in an agent's console: the clipboard's text, and Control-V when
/// it holds none, as a picture, which Claude Code and Codex read themselves
/// on Control-V. The owner's word of 2026-10-22: «Cmd-v не работает
/// в сессии. я вставлял картинки для тебя через Ctrl-v».
final class PasteClipboard extends ConsoleKeyOutcome {
  const PasteClipboard();
}

/// Control-Tab, and Shift with it: the window's, which turns its centre to
/// the console or terminal shown before. The program in the console never
/// hears it. See `RecentStops` in lib/window/recent_stops.dart.
final class TurnCentre extends ConsoleKeyOutcome {
  const TurnCentre({required this.back});

  /// Shift was held: a step forward again in the round of presses.
  final bool back;
}

/// Command-C with nothing chosen in xterm2: the program's, told with Super
/// as Ghostty and kitty tell it when they have nothing of their own to
/// copy. Claude Code copies what it chose itself on it, as on Control-C:
/// «я отключил автокопирование в claude. копирование по Cmd-C не
/// работает, работает только по Ctrl-C. что не так?» (the owner,
/// 2026-11-27). xterm2 would take the key for its copy, and with nothing
/// chosen copy nothing.
final class CommandToProgram extends ConsoleKeyOutcome {
  const CommandToProgram();
}

/// Tells [terminal]'s program Command-C, [event] of it, as kitty's protocol
/// says the key with Super: [CommandToProgram]. Under the program's flags
/// xterm2 says it, its release too where they ask for one; with no flags
/// set, CSI 99;9u for the press and nothing for the release, which a
/// program reading CSI u whatever its flags understands
/// ([ConsoleKeyRouter] `readsCsiU`).
void tellCommandC(Terminal terminal, KeyEvent event) {
  if (terminal.kittyKeyboardMode == 0) {
    if (event is! KeyUpEvent) terminal.onOutput?.call('\x1b[99;9u');
    return;
  }
  terminal.keyInput(
    TerminalKey.keyC,
    superKey: true,
    type: switch (event) {
      KeyUpEvent() => TerminalKeyEventType.release,
      KeyRepeatEvent() => TerminalKeyEventType.repeat,
      _ => TerminalKeyEventType.press,
    },
  );
}

/// Command-F in an agent's console: its History, opened where it is closed,
/// to find in. The owner's word of 2026-11-19: «сделай перехват Cmd-F
/// в консоли - открывай историю, если она закрыта, в фильтре "Всё" и ищи
/// там». See [FindInHistoryIntent].
final class FindInHistory extends ConsoleKeyOutcome {
  const FindInHistory();
}

/// What a console asks of the History drawer around it on Command-F: see
/// [FindInHistory]. With no drawer to ask, the key is the menu bar's.
final class FindInHistoryIntent extends Intent {
  const FindInHistoryIntent();
}

/// What a console asks of the window around it on Control-Tab, and what the
/// window's own shortcut says where no console has the keys.
final class TurnCentreIntent extends Intent {
  const TurnCentreIntent({required this.back});
  final bool back;
}

/// What ⌘J and «View → Terminal» do to the bottom terminal.
enum BottomStep { openAndFocus, focus, hide }

/// The spec's table: closed, it opens with the keys; open without them, it
/// takes them; open with them, it hides.
BottomStep bottomStep({required bool open, required bool focused}) =>
    switch ((open, focused)) {
      (false, _) => BottomStep.openAndFocus,
      (true, false) => BottomStep.focus,
      (true, true) => BottomStep.hide,
    };

/// The rule for one key event, given whether kitty's protocol is on.
///
/// [held] is the keys down at the time, [HardwareKeyboard]'s when not given;
/// only Shift, Control, Option and Command count, as `ConsoleKeys` in
/// macos/Runner/AppConsole.swift counted them.
///
/// - Shift-Return, and Shift with the keypad's Enter, is a new line: ESC CR,
///   what Claude Code's `/terminal-setup` makes VS Code, Zed and Alacritty
///   send. xterm2 sends `ESC[27;2;13~` for it. Under kitty's protocol the
///   program asked to be told Shift, and xterm2 tells it. At a shell's
///   prompt, [atPrompt], it is Return, as in Terminal.app: zsh takes ESC CR
///   for a new line in the line, and the owner meant to run it.
/// - Command-Left and Command-Right go to the ends of the line, kitty or not:
///   Control-A and Control-E, as iTerm2's «Natural Text Editing» sends them.
/// - Command-Up is the project's history where there is one, [history]; the
///   menu bar has no key there. Control-R is the shell's own search.
/// - Command-V is [PasteClipboard] where the console says [paste]: a
///   clipboard with no text is Control-V there. On Linux it is
///   Control-Shift-V ([linuxPaste], the system's when not given).
/// - [reveal], the shortcut in force for it, is [RevealFolder]: Option-
///   Command-R by default. By the key's place on Linux, as the menu's.
/// - Command-F is [FindInHistory] where the console says [find].
/// - On Linux ([linuxKeys], the system's when not given) Control-Shift
///   stands for Command in Command-Up, -Down and -F.
/// - Control-Tab, with Shift or without, is [TurnCentre]: the window's.
/// - Option-Left and Option-Right are xterm2's: on macOS its keytab says
///   them ESC b and ESC f, a word back and forward, as SwiftTerm did, and
///   under kitty's protocol it says them the protocol's way.
/// - Command-C is the program's, [CommandToProgram], where the console
///   says [commandC]: xterm2 has nothing chosen, and the program's own
///   choice is out of its sight.
/// - Command with C, V or A is xterm2's copy, paste and select-all.
/// - Any other key with Command, and Command itself, is the menu bar's: Q, W,
///   comma. Command's own release comes when Flutter no longer counts it
///   held, so it goes by the key, not by what is held.
/// - Everything else is xterm2's, Control-backquote too: the bottom terminal
///   opens on ⌘J, a key of the menu bar.
///
/// A release of a key whose press sends our bytes sends nothing.
ConsoleKeyOutcome consoleKey(
  KeyEvent event, {
  required bool kitty,
  Set<LogicalKeyboardKey>? held,
  bool history = false,
  bool atPrompt = false,
  bool paste = false,
  Shortcut? reveal,
  bool find = false,
  bool commandC = false,
  bool? linuxPaste,
  bool? linuxKeys,
}) {
  final key = event.logicalKey;
  if (key == LogicalKeyboardKey.metaLeft ||
      key == LogicalKeyboardKey.metaRight) {
    return const LeaveToMenu();
  }
  final down = held ?? HardwareKeyboard.instance.logicalKeysPressed;
  // The keyboard's own, by the keys' places too on Linux (heldModifiers):
  // a layout switched by Alt+Shift types «Group Next» for one of them.
  final placed = held == null ? heldModifiers() : null;
  bool either(LogicalKeyboardKey left, LogicalKeyboardKey right) =>
      down.contains(left) || down.contains(right);
  final shift =
      either(LogicalKeyboardKey.shiftLeft, LogicalKeyboardKey.shiftRight) ||
      (placed?.shift ?? false);
  final control =
      either(LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.controlRight) ||
      (placed?.control ?? false);
  final option =
      either(LogicalKeyboardKey.altLeft, LogicalKeyboardKey.altRight) ||
      (placed?.alt ?? false);
  final command =
      either(LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.metaRight) ||
      (placed?.meta ?? false);
  SendBytes send(String bytes) => SendBytes(event is KeyUpEvent ? '' : bytes);

  final isReturn =
      key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter;
  if (isReturn && shift && !control && !option && !command) {
    if (kitty) return const LeaveToTerminal();
    return send(atPrompt ? '\r' : '\x1b\r');
  }
  if (command && !shift && !control && !option) {
    if (key == LogicalKeyboardKey.arrowLeft) return send('\x01');
    if (key == LogicalKeyboardKey.arrowRight) return send('\x05');
    // Command-Down opens it too, under the line rather than over it; the
    // window names only Command-Up.
    if (history &&
        (key == LogicalKeyboardKey.arrowUp ||
            key == LogicalKeyboardKey.arrowDown)) {
      return SearchHistory(upward: key == LogicalKeyboardKey.arrowUp);
    }
    if (paste && key == LogicalKeyboardKey.keyV) {
      return const PasteClipboard();
    }
    if (find && key == LogicalKeyboardKey.keyF) return const FindInHistory();
    if (commandC && key == LogicalKeyboardKey.keyC) {
      return const CommandToProgram();
    }
    if (_editing.contains(key)) return const LeaveToTerminal();
  }
  // Linux: the Mac's Command is Control-Shift there, Option Alt (task 111,
  // design §4); Command-Left and -Right have Home and End.
  if ((linuxKeys ?? consolePastesWithControlShift) &&
      control &&
      shift &&
      !command) {
    final up = key == LogicalKeyboardKey.arrowUp;
    if (!option && history && (up || key == LogicalKeyboardKey.arrowDown)) {
      return SearchHistory(upward: up);
    }
    if (!option && find && key == LogicalKeyboardKey.keyF) {
      return const FindInHistory();
    }
  }
  if (reveal != null &&
      command == reveal.command &&
      option == reveal.alt &&
      shift == reveal.shift &&
      control == reveal.control &&
      ((linuxKeys ?? consolePastesWithControlShift)
          ? event.physicalKey == reveal.physical
          : key == reveal.logical)) {
    return const RevealFolder();
  }
  // Linux: Control-Shift-V, as in Konsole, is what Command-V is on the
  // Mac (task 111, design §4); xterm2's own paste of it, text alone, goes.
  if (paste &&
      (linuxPaste ?? consolePastesWithControlShift) &&
      control &&
      shift &&
      !option &&
      !command &&
      key == LogicalKeyboardKey.keyV) {
    return const PasteClipboard();
  }
  if (key == LogicalKeyboardKey.tab && control && !option && !command) {
    return TurnCentre(back: shift);
  }
  if (command) return const LeaveToMenu();
  return const LeaveToTerminal();
}

/// Command's keys that xterm2 answers itself: copy, paste, select-all.
final _editing = {
  LogicalKeyboardKey.keyC,
  LogicalKeyboardKey.keyV,
  LogicalKeyboardKey.keyA,
};

/// Applies [consoleKey] and remembers where each key's press went, so its
/// repeat and release go there too.
///
/// Command let go before W would otherwise hand W's release to xterm2, and
/// under kitty's flag 2 the program would hear a key go up it never saw go
/// down; Q pressed before Command would lose its release to the menu.
///
/// With [_search], Command-Up and Command-Down ask it, saying which arrow,
/// and go to the menu bar when it declines, as any other key with Command.
/// With [_atPrompt], Shift-Return asks it: see [consoleKey].
/// With [_paste], Command-V's press calls it instead of xterm2's paste.
/// With [_reveal], the press of [_revealKeys] calls it.
/// With [_finds], Command-F's press asks the [FindInHistoryIntent] of the
/// drawer around, and with none to ask the key is the menu bar's.
/// Control-Tab's press and its repeats ask the window's [TurnCentreIntent];
/// a console with no window around it to ask lets xterm2 have the key.
/// With [_chosen] and [_commandC], Command-C with nothing chosen in xterm2
/// goes to [_commandC], its repeats and release too: [CommandToProgram].
/// That is where the program can be told Command: under kitty's protocol,
/// or always where it [_readsCsiU].
final class ConsoleKeyRouter {
  ConsoleKeyRouter({
    required this._kitty,
    required this._send,
    this._search,
    this._atPrompt,
    this._paste,
    this._reveal,
    this._revealKeys,
    this._finds = false,
    this._chosen,
    this._commandC,
    this._readsCsiU = false,
  });

  final bool Function() _kitty;
  final void Function(String bytes) _send;
  final bool Function(bool upward)? _search;
  final bool Function()? _atPrompt;
  final void Function()? _paste;
  final void Function()? _reveal;

  /// The shortcut in force of [_reveal], asked at each press; null for none.
  final Shortcut? Function()? _revealKeys;
  final bool _finds;

  /// Whether xterm2 has words chosen, which Command-C copies.
  final bool Function()? _chosen;

  /// Tells the program the key of [event] with Super, as kitty's protocol
  /// says it: its press, repeat or release.
  final void Function(KeyEvent event)? _commandC;

  /// The program reads keys said as CSI u whatever kitty's flags it set:
  /// Claude Code does, and under `claude attach` it sets none, as the
  /// owner's console showed on 2026-11-27.
  final bool _readsCsiU;
  final _pressed = <PhysicalKeyboardKey, ConsoleKeyOutcome>{};

  /// Whether [event] is Command-V, [_paste]'s or xterm2's own: the one key
  /// over a console the journal tells of, and nothing of what it put there.
  static bool _pastes(KeyEvent event) {
    final down = heldModifiers();
    if (event.logicalKey != LogicalKeyboardKey.keyV || down.alt) {
      return false;
    }
    return consolePastesWithControlShift
        ? down.control && down.shift && !down.meta
        : down.meta && !down.shift && !down.control;
  }

  /// Whether Command-C is the program's now: nothing chosen in xterm2, and
  /// the program can be told Command.
  bool get _copiesItself =>
      _commandC != null &&
      _chosen != null &&
      !_chosen() &&
      (_readsCsiU || _kitty());

  /// «Edit → Copy»: tells the program Command-C, pressed and let go, where
  /// the key would be its; false where the key is xterm2's.
  bool copyFromMenu() {
    if (!_copiesItself) return false;
    const physical = PhysicalKeyboardKey.keyC;
    const logical = LogicalKeyboardKey.keyC;
    _commandC!(
      const KeyDownEvent(
        physicalKey: physical,
        logicalKey: logical,
        timeStamp: Duration.zero,
      ),
    );
    _commandC(
      const KeyUpEvent(
        physicalKey: physical,
        logicalKey: logical,
        timeStamp: Duration.zero,
      ),
    );
    return true;
  }

  /// For TerminalView.onKeyEvent.
  ///
  /// `skipRemainingHandlers` stops the key in Flutter and still tells the
  /// system it went unhandled, so macOS gives it to the menu bar.
  KeyEventResult onKeyEvent(FocusNode node, KeyEvent event) {
    final history = _search != null;
    ConsoleKeyOutcome decide() => consoleKey(
      event,
      kitty: _kitty(),
      history: history,
      atPrompt: _atPrompt?.call() ?? false,
      paste: _paste != null,
      reveal: _reveal == null ? null : _revealKeys?.call(),
      find: _finds,
      commandC: _copiesItself,
    );
    var outcome = switch (event) {
      KeyUpEvent() => _pressed.remove(event.physicalKey) ?? decide(),
      KeyRepeatEvent() => _pressed[event.physicalKey] ?? decide(),
      _ => _pressed[event.physicalKey] = decide(),
    };
    // Declined, it is the menu bar's, its release too.
    if (outcome is SearchHistory &&
        event is! KeyUpEvent &&
        !_search!(outcome.upward)) {
      outcome = _pressed[event.physicalKey] = const LeaveToMenu();
    }
    if (event is KeyDownEvent && _pastes(event)) {
      act(const Act(OwnerAction.consolePaste, by: ActBy.key));
    }
    switch (outcome) {
      case SendBytes(:final bytes):
        if (event is! KeyUpEvent && bytes.isNotEmpty) _send(bytes);
        return KeyEventResult.handled;
      case LeaveToMenu():
        return KeyEventResult.skipRemainingHandlers;
      case LeaveToTerminal():
        return KeyEventResult.ignored;
      case SearchHistory():
        return KeyEventResult.handled;
      case PasteClipboard():
        if (event is KeyDownEvent) _paste!();
        return KeyEventResult.handled;
      case RevealFolder():
        if (event is KeyDownEvent) {
          act(const Act(OwnerAction.folderReveal, by: ActBy.key));
          _reveal!();
        }
        return KeyEventResult.handled;
      case CommandToProgram():
        _commandC!(event);
        return KeyEventResult.handled;
      case FindInHistory():
        final context = node.context;
        if (context == null ||
            Actions.maybeFind<FindInHistoryIntent>(context) == null) {
          return KeyEventResult.skipRemainingHandlers;
        }
        if (event is KeyDownEvent) {
          act(
            const Act(OwnerAction.editCommand, by: ActBy.key, what: ActOf.find),
          );
          Actions.invoke(context, const FindInHistoryIntent());
        }
        return KeyEventResult.handled;
      case TurnCentre(:final back):
        final context = node.context;
        if (context == null ||
            Actions.maybeFind<TurnCentreIntent>(context) == null) {
          return KeyEventResult.ignored;
        }
        if (event is! KeyUpEvent) {
          Actions.invoke(context, TurnCentreIntent(back: back));
        }
        return KeyEventResult.handled;
    }
  }
}
