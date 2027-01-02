import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, visibleForTesting;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show SingleActivator;

import 'places.dart';

/// The system whose keys the window answers: the one it runs on, or a
/// test's.
@visibleForTesting
PlacesSystem? debugKeysSystem;

/// By Flutter's platform, not the machine's: a test is the Mac's unless it
/// says Linux, wherever it runs (the window's tests run on ubuntu in CI).
PlacesSystem get _keysSystem =>
    debugKeysSystem ??
    (defaultTargetPlatform == TargetPlatform.linux
        ? PlacesSystem.linux
        : PlacesSystem.macos);

/// The modifiers held. On Linux each counts by what its key types or by the
/// key's place: with the layout switched by two modifiers together (xkb's
/// `grp:alt_shift_toggle`, Fedora's for a Russian layout, or
/// `grp:ctrl_shift_toggle`) the second of the two types `ISO_Next_Group`,
/// which Flutter counts as no modifier: Control-Alt-Shift-R came to the
/// window as Control-Alt and «Group Next» with R (task 111).
({bool control, bool shift, bool alt, bool meta}) heldModifiers([
  HardwareKeyboard? keys,
]) {
  final held = keys ?? HardwareKeyboard.instance;
  if (_keysSystem != PlacesSystem.linux) {
    return (
      control: held.isControlPressed,
      shift: held.isShiftPressed,
      alt: held.isAltPressed,
      meta: held.isMetaPressed,
    );
  }
  final at = held.physicalKeysPressed;
  bool placed(PhysicalKeyboardKey left, PhysicalKeyboardKey right) =>
      at.contains(left) || at.contains(right);
  return (
    control:
        held.isControlPressed ||
        placed(
          PhysicalKeyboardKey.controlLeft,
          PhysicalKeyboardKey.controlRight,
        ),
    shift:
        held.isShiftPressed ||
        placed(PhysicalKeyboardKey.shiftLeft, PhysicalKeyboardKey.shiftRight),
    alt:
        held.isAltPressed ||
        placed(PhysicalKeyboardKey.altLeft, PhysicalKeyboardKey.altRight),
    meta:
        held.isMetaPressed ||
        placed(PhysicalKeyboardKey.metaLeft, PhysicalKeyboardKey.metaRight),
  );
}

/// Whether [key] pressed with the modifiers [keys] holds is the system's
/// paste in a field of words: Command-V on the Mac; Control-V on Linux, where
/// Meta-V opens Plasma's clipboard history (task 111, design §4).
bool pastesInField(
  LogicalKeyboardKey key,
  HardwareKeyboard keys, {
  PlacesSystem? system,
}) {
  final held = heldModifiers(keys);
  if (key != LogicalKeyboardKey.keyV || held.shift || held.alt) {
    return false;
  }
  return switch (system ?? _keysSystem) {
    PlacesSystem.macos => held.meta && !held.control,
    PlacesSystem.linux => held.control && !held.meta,
  };
}

/// Whether the keys pasted into a console are Control-Shift-V, Linux's, as
/// in Konsole: Control-V is the terminal's own there.
bool get consolePastesWithControlShift => _keysSystem == PlacesSystem.linux;

/// Whether the modifier the Mac's Command stands for in a click and in the
/// keys of the window's own views is held: Command on the Mac, Control on
/// Linux, as KDE has it (Ctrl-click, Ctrl+C), where Super is the system's
/// (task 111).
bool primaryHeld([HardwareKeyboard? keys]) {
  final held = heldModifiers(keys);
  return switch (_keysSystem) {
    PlacesSystem.macos => held.meta,
    PlacesSystem.linux => held.control,
  };
}

/// The other of Command and Control: Control on the Mac, Super on Linux. A
/// check that wants Command alone wants this one let go.
bool otherHeld([HardwareKeyboard? keys]) {
  final held = heldModifiers(keys);
  return switch (_keysSystem) {
    PlacesSystem.macos => held.control,
    PlacesSystem.linux => held.meta,
  };
}

/// Whether [key] is the [primaryHeld] modifier's own key: what lights the
/// links under a still pointer as it goes down or up.
bool isPrimaryKey(LogicalKeyboardKey key) => switch (_keysSystem) {
  PlacesSystem.macos =>
    key == LogicalKeyboardKey.metaLeft ||
        key == LogicalKeyboardKey.metaRight ||
        key == LogicalKeyboardKey.meta,
  PlacesSystem.linux =>
    key == LogicalKeyboardKey.controlLeft ||
        key == LogicalKeyboardKey.controlRight ||
        key == LogicalKeyboardKey.control,
};

/// Command with [key] in a view: Control with it on Linux.
SingleActivator primaryActivator(
  LogicalKeyboardKey key, {
  bool shift = false,
  bool alt = false,
}) => switch (_keysSystem) {
  PlacesSystem.macos => SingleActivator(
    key,
    meta: true,
    shift: shift,
    alt: alt,
  ),
  PlacesSystem.linux => SingleActivator(
    key,
    control: true,
    shift: shift,
    alt: alt,
  ),
};

/// Whether [event] is Command-', Control-' on Linux: what quotes the words
/// chosen on a page. By what the key types, and by its place where that is a
/// letter of another script: Flutter takes `ъ` to `]` of a Russian layout for
/// no key of ASCII, as it does letters, and the key of `'` comes as `э`. A
/// layout that has another sign of ASCII there (Dvorak's `-`) keeps it.
bool isQuoteKey(KeyEvent event, [HardwareKeyboard? keys]) {
  final held = heldModifiers(keys);
  if (!primaryHeld(keys) || otherHeld(keys) || held.shift || held.alt) {
    return false;
  }
  final key = event.logicalKey;
  return key == LogicalKeyboardKey.quoteSingle ||
      event.physicalKey == PhysicalKeyboardKey.quote && key.keyId > 0x7f;
}

/// Whether Command alone, or with Option ([alt]) and Shift as asked, is
/// held over a console: Control-Shift on Linux, where Shift is part of it
/// and cannot be asked apart.
bool consoleCommandHeld([HardwareKeyboard? keys]) {
  final held = heldModifiers(keys);
  return switch (_keysSystem) {
    PlacesSystem.macos => held.meta && !held.control,
    PlacesSystem.linux => held.control && held.shift && !held.meta,
  };
}

/// Whether the window answers Linux's keys: the words that name keys and
/// the file manager pick Linux's then.
bool get keysAreLinux => _keysSystem == PlacesSystem.linux;
