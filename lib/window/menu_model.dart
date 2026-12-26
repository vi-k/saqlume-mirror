import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show SingleActivator;

import '../core/model/sign_style.dart';
import '../core/native/host_menu_state.dart';
import '../core/platform/platform_keys.dart';

export '../core/native/host_menu_state.dart';

/// What an item does: the command the Mac host sends the window under
/// `saqlume/window`, the same [method] with the same [arguments] — one path
/// for both systems — or one of the window's own on Linux: [quit], [about],
/// [saveLog], [revealLog].
@immutable
class MenuCommand {
  const MenuCommand(this.method, [this.arguments = const {}]);

  final String method;
  final Map<String, Object?> arguments;

  static const quit = 'quit';
  static const about = 'about';
  static const saveLog = 'saveLog';
  static const revealLog = 'revealLog';

  @override
  bool operator ==(Object other) =>
      other is MenuCommand &&
      other.method == method &&
      mapEquals(other.arguments, arguments);

  @override
  int get hashCode => Object.hash(
    method,
    Object.hashAllUnordered(
      arguments.entries.map((entry) => Object.hash(entry.key, entry.value)),
    ),
  );

  @override
  String toString() => 'MenuCommand($method, $arguments)';
}

/// An item's keys on Linux: the Mac's Command becomes Control with Shift, as
/// in Konsole, for Control with a letter is the terminal's; Option becomes
/// Alt (task 111, design §4). Matched by the key's place on the keyboard
/// ([physical]), not by what it types: Control-Shift-1 types «!», and other
/// layouts put the letters elsewhere. [logical] is what the item shows.
@immutable
class MenuKey {
  const MenuKey(
    this.physical,
    this.logical, {
    this.control = true,
    this.shift = true,
    this.alt = false,
  });

  final PhysicalKeyboardKey physical;
  final LogicalKeyboardKey logical;
  final bool control;
  final bool shift;
  final bool alt;

  /// Whether [event] is this key with exactly these modifiers held.
  /// The modifiers by [heldModifiers]: a layout switched by Alt+Shift makes
  /// one of them «Group Next».
  bool matches(KeyEvent event, HardwareKeyboard keys) {
    final held = heldModifiers(keys);
    return event.physicalKey == physical &&
        held.control == control &&
        held.shift == shift &&
        held.alt == alt &&
        !held.meta;
  }

  SingleActivator get activator =>
      SingleActivator(logical, control: control, shift: shift, alt: alt);
}

/// An item of the bar, a menu of the bar or a line between items.
@immutable
class MenuNode {
  const MenuNode(
    this.label, {
    this.command,
    this.key,
    this.enabled = true,
    this.checked,
    this.children = const [],
    this.keyShownOnly = false,
  }) : divider = false;

  const MenuNode._divider()
    : label = '',
      command = null,
      key = null,
      enabled = false,
      checked = null,
      children = const [],
      keyShownOnly = false,
      divider = true;

  static const separator = MenuNode._divider();

  final String label;
  final MenuCommand? command;
  final MenuKey? key;
  final bool enabled;

  /// A tick, or none: null for an item that is no choice.
  final bool? checked;
  final List<MenuNode> children;

  /// The key is a text field's own, Control-C and the like: shown beside
  /// the item, answered by the field, not by the menu.
  final bool keyShownOnly;
  final bool divider;
}

const _n = MenuKey(PhysicalKeyboardKey.keyN, LogicalKeyboardKey.keyN);
const _t = MenuKey(PhysicalKeyboardKey.keyT, LogicalKeyboardKey.keyT);
const _o = MenuKey(PhysicalKeyboardKey.keyO, LogicalKeyboardKey.keyO);
const _r = MenuKey(
  PhysicalKeyboardKey.keyR,
  LogicalKeyboardKey.keyR,
  alt: true,
);
const _comma = MenuKey(PhysicalKeyboardKey.comma, LogicalKeyboardKey.comma);
const _q = MenuKey(PhysicalKeyboardKey.keyQ, LogicalKeyboardKey.keyQ);
const _j = MenuKey(PhysicalKeyboardKey.keyJ, LogicalKeyboardKey.keyJ);
const _y = MenuKey(PhysicalKeyboardKey.keyY, LogicalKeyboardKey.keyY);
const _f = MenuKey(PhysicalKeyboardKey.keyF, LogicalKeyboardKey.keyF);
const _f3 = MenuKey(
  PhysicalKeyboardKey.f3,
  LogicalKeyboardKey.f3,
  control: false,
  shift: false,
);
const _shiftF3 = MenuKey(
  PhysicalKeyboardKey.f3,
  LogicalKeyboardKey.f3,
  control: false,
);
const _sections = [
  MenuKey(PhysicalKeyboardKey.digit1, LogicalKeyboardKey.digit1),
  MenuKey(PhysicalKeyboardKey.digit2, LogicalKeyboardKey.digit2),
  MenuKey(PhysicalKeyboardKey.digit3, LogicalKeyboardKey.digit3),
];

/// A field's own keys, shown in «Edit».
MenuKey _field(
  PhysicalKeyboardKey physical,
  LogicalKeyboardKey logical, {
  bool shift = false,
}) => MenuKey(physical, logical, shift: shift);

/// The right panel's tabs in the order of their buttons, each with its key
/// on Linux: Control-Shift with F1 to F7, the tab's number. The Mac keeps
/// ⌃⌘ with a letter (H, E, G, T, S, W, C). Control-Alt-Shift with the letter
/// went: with a layout switched by Alt+Shift (Fedora's for Russian) Plasma
/// sees Control-Alt with it, and Control-Alt-T opened Konsole; bare F keys
/// are mc's and htop's (the owner's word of 2026-12-18, task 111, questions
/// 8 to 10).
const panelTabs = [
  ('health', PhysicalKeyboardKey.f1, LogicalKeyboardKey.f1),
  ('explorer', PhysicalKeyboardKey.f2, LogicalKeyboardKey.f2),
  ('source', PhysicalKeyboardKey.f3, LogicalKeyboardKey.f3),
  ('todo', PhysicalKeyboardKey.f4, LogicalKeyboardKey.f4),
  ('routines', PhysicalKeyboardKey.f5, LogicalKeyboardKey.f5),
  ('world', PhysicalKeyboardKey.f6, LogicalKeyboardKey.f6),
  ('changes', PhysicalKeyboardKey.f7, LogicalKeyboardKey.f7),
];

/// The bar on Linux, in the Mac's order: «File», «Edit», «View», «Tools»,
/// «Help». «About», «Settings…» and «Quit» of the Mac's application menu go
/// to «Help» and «File»; «Window» is KWin's. Empty until the window has
/// told the words. [versionsScript] is the script «Tools» runs, null when
/// the build has none.
List<MenuNode> linuxMenus(HostMenuState state, {String? versionsScript}) {
  final view = state.view;
  final bar = state.bar;
  if (view == null || bar == null) return const [];
  MenuCommand section(String name) =>
      MenuCommand('openSection', {'section': name, 'by': 'viewMenu'});
  final tabWords = [
    view.health,
    view.explorer,
    view.source,
    view.todo,
    view.routines,
    view.worldTab,
    view.changesTab,
  ];
  return [
    MenuNode(
      view.file,
      children: [
        MenuNode(
          view.newSession,
          command: const MenuCommand('newSession'),
          key: _n,
        ),
        MenuNode(
          view.newSessionInFolder,
          enabled: state.recent.isNotEmpty,
          children: [
            for (final folder in state.recent)
              MenuNode(
                folder.title,
                command: MenuCommand('newSession', {'folder': folder.path}),
              ),
          ],
        ),
        MenuNode(
          view.newTerminal,
          command: const MenuCommand('newTerminal'),
          key: _t,
        ),
        MenuNode.separator,
        MenuNode(
          view.openInEditor,
          command: const MenuCommand('openInEditor'),
          key: _o,
          enabled: state.editor,
        ),
        MenuNode(
          view.revealInFinder,
          command: const MenuCommand('revealFolder'),
          key: _r,
          enabled: state.finder,
        ),
        MenuNode.separator,
        MenuNode(view.preferences, command: section('settings'), key: _comma),
        MenuNode.separator,
        MenuNode(
          state.quit,
          command: const MenuCommand(MenuCommand.quit),
          key: _q,
        ),
      ],
    ),
    MenuNode(
      bar.edit,
      children: [
        _edit(
          bar.undo,
          'undo',
          _field(PhysicalKeyboardKey.keyZ, LogicalKeyboardKey.keyZ),
        ),
        _edit(
          bar.redo,
          'redo',
          _field(
            PhysicalKeyboardKey.keyZ,
            LogicalKeyboardKey.keyZ,
            shift: true,
          ),
        ),
        MenuNode.separator,
        _edit(
          bar.cut,
          'cut',
          _field(PhysicalKeyboardKey.keyX, LogicalKeyboardKey.keyX),
        ),
        _edit(
          bar.copy,
          'copy',
          _field(PhysicalKeyboardKey.keyC, LogicalKeyboardKey.keyC),
        ),
        _edit(
          bar.paste,
          'paste',
          _field(PhysicalKeyboardKey.keyV, LogicalKeyboardKey.keyV),
        ),
        _edit(
          bar.selectAll,
          'selectAll',
          _field(PhysicalKeyboardKey.keyA, LogicalKeyboardKey.keyA),
        ),
        MenuNode.separator,
        MenuNode(
          bar.find,
          command: const MenuCommand('edit', {'action': 'find'}),
          key: _f,
        ),
        MenuNode(
          bar.findNext,
          command: const MenuCommand('edit', {'action': 'findNext'}),
          key: _f3,
        ),
        MenuNode(
          bar.findPrevious,
          command: const MenuCommand('edit', {'action': 'findPrevious'}),
          key: _shiftF3,
        ),
      ],
    ),
    MenuNode(
      bar.view,
      children: [
        MenuNode(
          view.overview,
          command: section('overview'),
          key: _sections[0],
        ),
        MenuNode(view.alerts, command: section('alerts'), key: _sections[1]),
        if (view.worldShown)
          MenuNode(view.world, command: section('world'), key: _sections[2]),
        MenuNode(
          view.panels,
          children: [
            for (final (index, (name, physical, logical)) in panelTabs.indexed)
              if (name != 'world' || state.world)
                MenuNode(
                  tabWords[index],
                  command: MenuCommand('toggleTab', {'tab': name}),
                  key: MenuKey(physical, logical),
                  enabled: name != 'changes' || state.changes,
                ),
          ],
        ),
        MenuNode(
          view.terminal,
          command: const MenuCommand('toggleBottomTerminal'),
          key: _j,
          enabled: state.terminal,
        ),
        MenuNode(
          view.history,
          command: const MenuCommand('toggleHistory'),
          key: _y,
        ),
        // No «Animation»: the signs stand still (`signsMayMove`), and the
        // Mac hides the item, the owner's word of 2026-11-21 «просто отключи
        // анимацию и убери из меню».
        MenuNode(
          view.signs,
          children: [
            for (final (style, word) in [
              (SignStyle.robots, view.robots),
              (SignStyle.cups, view.cups),
            ])
              MenuNode(
                word,
                command: MenuCommand('setSignStyle', {'style': style.name}),
                checked: state.signStyle == style,
              ),
          ],
        ),
      ],
    ),
    MenuNode(
      view.tools,
      children: [
        MenuNode(
          view.agentVersions,
          command: versionsScript == null
              ? null
              : MenuCommand('agentVersions', {'script': versionsScript}),
          enabled: versionsScript != null,
        ),
        MenuNode.separator,
        MenuNode(
          state.tracker ?? view.removeTracker,
          command: const MenuCommand('removeTracker'),
          enabled: state.tracker != null,
        ),
      ],
    ),
    MenuNode(
      bar.help,
      children: [
        MenuNode(bar.about, command: const MenuCommand(MenuCommand.about)),
        MenuNode.separator,
        MenuNode(view.saveLog, command: const MenuCommand(MenuCommand.saveLog)),
        MenuNode(
          view.revealLog,
          command: const MenuCommand(MenuCommand.revealLog),
        ),
      ],
    ),
  ];
}

MenuNode _edit(String label, String action, MenuKey key) => MenuNode(
  label,
  command: MenuCommand('edit', {'action': action}),
  key: key,
  keyShownOnly: true,
);

/// The command whose keys [event] is, among the available items of
/// [menus] the menu answers itself; none when the key is someone else's.
MenuCommand? menuCommandFor(
  List<MenuNode> menus,
  KeyEvent event,
  HardwareKeyboard keys,
) {
  for (final node in menus) {
    if (node.divider || !node.enabled) continue;
    if (node.key case final key?
        when !node.keyShownOnly &&
            node.command != null &&
            key.matches(event, keys)) {
      return node.command;
    }
    if (menuCommandFor(node.children, event, keys) case final found?) {
      return found;
    }
  }
  return null;
}
