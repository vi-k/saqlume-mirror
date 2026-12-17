import 'package:flutter/widgets.dart';

/// Closes every menu open under [context]: each [RawMenuAnchor], which the
/// window's menus are made of, and the menu of a selection or a field.
///
/// Flutter closes a menu for a press outside it, a scroll under it and a
/// window of another size, but not for what the window shows being changed by
/// a key: the menu stayed over another place, whose it is not — the owner on
/// 2026-12-17, «общая проблема - меню не закрывается при Ctrl-Tab».
///
/// The menus are looked for in the tree, not kept in a list: a menu made
/// anywhere is found with nothing to add where it is made.
void closeOpenMenus(BuildContext context) {
  final open = <MenuController>[];
  void visit(Element element) {
    if (element.widget case RawMenuAnchor(:final controller)
        when controller.isOpen) {
      open.add(controller);
    }
    element.visitChildren(visit);
  }

  context.visitChildElements(visit);
  // Once they are all found: closing one changes the tree.
  for (final menu in open) {
    menu.close();
  }
  ContextMenuController.removeAny();
}
