import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show SingleActivator;

import '../platform/platform_keys.dart';

/// What of the window the owner has under keys of their choice (task 564),
/// each with the key of its setting and the shortcut it has until then, the
/// Mac's and Linux's. The helper's side is `SettingCatalog.shortcuts`; one
/// fixture holds the two together.
///
/// On Linux the Mac's Command becomes Control with Shift, as in Konsole, for
/// Control with a letter is the terminal's; Option becomes Alt (task 111,
/// design §4). The panel's tabs have F1 to F7 there: Control-Alt-Shift with
/// the Mac's letter went, for with a layout switched by Alt+Shift (Fedora's
/// for Russian) Plasma sees Control-Alt with it, and Control-Alt-T opened
/// Konsole; bare F keys are mc's and htop's (the owner's word of 2026-12-18,
/// task 111, questions 8 to 10).
enum WindowAction {
  newSession('new_session', 'cmd+n', 'ctrl+shift+n'),
  newTerminal('new_terminal', 'cmd+t', 'ctrl+shift+t'),
  openInEditor('open_in_editor', 'cmd+o', 'ctrl+shift+o'),
  revealFolder('reveal_folder', 'alt+cmd+r', 'ctrl+alt+shift+r'),
  overview('overview', 'cmd+1', 'ctrl+shift+1'),
  alerts('alerts', 'cmd+2', 'ctrl+shift+2'),
  terminal('terminal', 'cmd+j', 'ctrl+shift+j'),
  history('history', 'cmd+y', 'ctrl+shift+y'),
  health('tab_health', 'ctrl+cmd+h', 'ctrl+shift+f1'),
  explorer('tab_explorer', 'ctrl+cmd+e', 'ctrl+shift+f2'),
  source('tab_source', 'ctrl+cmd+g', 'ctrl+shift+f3'),
  tracker('tab_tracker', 'ctrl+cmd+t', 'ctrl+shift+f4'),
  routines('tab_routines', 'ctrl+cmd+s', 'ctrl+shift+f5'),
  queues('tab_queues', 'ctrl+cmd+u', 'ctrl+shift+f6'),
  changes('tab_changes', 'ctrl+cmd+c', 'ctrl+shift+f7');

  const WindowAction(String name, this._onMac, this._onLinux)
    : key = 'keys.$name';

  /// The key of its setting.
  final String key;
  final String _onMac;
  final String _onLinux;

  Shortcut get byDefault => Shortcut.parse(keysAreLinux ? _onLinux : _onMac)!;
}

/// A shortcut of the window: modifiers and a letter, a digit or F1 to F12.
@immutable
final class Shortcut {
  const Shortcut(
    this.key, {
    this.control = false,
    this.alt = false,
    this.shift = false,
    this.command = false,
  });

  /// Of the settings file's words, «alt+cmd+r»; null for what is none.
  static Shortcut? parse(String text) {
    final parts = text.split('+');
    final key = parts.removeLast();
    if (!_key.hasMatch(key) || !_modifiers.containsAll(parts)) return null;
    return Shortcut(
      key,
      control: parts.contains('ctrl'),
      alt: parts.contains('alt'),
      shift: parts.contains('shift'),
      command: parts.contains('cmd'),
    );
  }

  static final _key = RegExp(r'^([a-z0-9]|f[1-9]|f1[0-2])$');
  static const _modifiers = {'ctrl', 'alt', 'shift', 'cmd'};

  /// «a» to «z», «0» to «9», «f1» to «f12».
  final String key;
  final bool control;
  final bool alt;
  final bool shift;
  final bool command;

  int? get _function => key.length > 1 ? int.parse(key.substring(1)) : null;

  /// What the key types, as a menu shows it.
  LogicalKeyboardKey get logical =>
      LogicalKeyboardKey.findKeyByKeyId(switch (_function) {
        final number? => LogicalKeyboardKey.f1.keyId + number - 1,
        null => key.codeUnitAt(0),
      })!;

  /// The key's place on the keyboard, whatever the layout puts there.
  PhysicalKeyboardKey get physical => PhysicalKeyboardKey.findKeyByCode(
    switch ((_function, int.tryParse(key))) {
      (final number?, _) => PhysicalKeyboardKey.f1.usbHidUsage + number - 1,
      (_, 0) => PhysicalKeyboardKey.digit0.usbHidUsage,
      (_, final digit?) => PhysicalKeyboardKey.digit1.usbHidUsage + digit - 1,
      _ =>
        PhysicalKeyboardKey.keyA.usbHidUsage +
            key.codeUnitAt(0) -
            'a'.codeUnitAt(0),
    },
  )!;

  SingleActivator get activator => SingleActivator(
    logical,
    control: control,
    alt: alt,
    shift: shift,
    meta: command,
  );

  /// As the window's words name it: «⌥⌘R», «Ctrl+Alt+Shift+R».
  String get said {
    final named = key.toUpperCase();
    if (!keysAreLinux) {
      return '${control ? '⌃' : ''}${alt ? '⌥' : ''}${shift ? '⇧' : ''}'
          '${command ? '⌘' : ''}$named';
    }
    return [
      if (control) 'Ctrl',
      if (alt) 'Alt',
      if (shift) 'Shift',
      if (command) 'Meta',
      named,
    ].join('+');
  }

  @override
  bool operator ==(Object other) =>
      other is Shortcut &&
      other.key == key &&
      other.control == control &&
      other.alt == alt &&
      other.shift == shift &&
      other.command == command;

  @override
  int get hashCode => Object.hash(key, control, alt, shift, command);

  @override
  String toString() => said;
}

/// [label] and, in brackets, the [keys] that do the same; [label] alone where
/// the owner left it no shortcut.
String withKeys(String label, Shortcut? keys) =>
    keys == null ? label : '$label (${keys.said})';
