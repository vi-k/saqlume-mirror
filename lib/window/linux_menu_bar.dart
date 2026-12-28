import 'package:material_ui/material_ui.dart';

import '../core/model/window_values.dart';
import 'menu_model.dart';

/// The window's own menu bar on Linux, under KWin's title bar, as Konsole
/// has it: the owner's word of 2026-12-18 (task 111, design §4). Its items
/// do what the Mac's menu bar does, through [onCommand]; their keys are
/// answered by the window before whoever holds them ([menuCommandFor]),
/// and only shown here.
class LinuxMenuBar extends StatelessWidget {
  const LinuxMenuBar({
    super.key,
    required this.menu,
    required this.onCommand,
    this.versionsScript,
  });

  final HostMenuState menu;
  final void Function(MenuCommand command) onCommand;
  final String? versionsScript;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: menu,
    builder: (context, _) {
      final menus = linuxMenus(
        menu,
        WindowValues.of(context),
        versionsScript: versionsScript,
      );
      return Row(
        children: [
          Expanded(
            child: MenuBar(
              style: const MenuStyle(
                elevation: WidgetStatePropertyAll(0),
                padding: WidgetStatePropertyAll(
                  EdgeInsets.symmetric(horizontal: 4),
                ),
              ),
              children: [for (final node in menus) _node(node)],
            ),
          ),
        ],
      );
    },
  );

  Widget _node(MenuNode node) {
    if (node.divider) return const Divider(height: 8);
    if (node.children.isNotEmpty) {
      return SubmenuButton(
        menuChildren: node.enabled
            ? [for (final child in node.children) _node(child)]
            : const [],
        child: Text(node.label),
      );
    }
    final command = node.command;
    return MenuItemButton(
      shortcut: node.key?.activator,
      leadingIcon: switch (node.checked) {
        true => const Icon(Icons.check, size: 16),
        false => const SizedBox(width: 16),
        null => null,
      },
      onPressed: node.enabled && command != null
          ? () => onCommand(command)
          : null,
      child: Text(node.label),
    );
  }
}
