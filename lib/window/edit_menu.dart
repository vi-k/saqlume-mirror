import 'package:flutter/widgets.dart';

import '../console/console_keys.dart' show FindInHistoryIntent;
import '../markdown/md_find_bar.dart' show MenuFindIntent, MenuFindStepIntent;

/// «Edit → Paste» where the focus is in a view that pastes its own way: an
/// agent's console pastes as its Command-V does, a picture included. Found
/// before [PasteTextIntent], which xterm2 answers with the text alone.
class MenuPasteIntent extends Intent {
  const MenuPasteIntent();
}

/// The items of «Edit», by the names the host sends them under.
enum EditCommand {
  undo,
  redo,
  cut,
  copy,
  paste,
  selectAll,
  find,
  findNext,
  findPrevious,
}

/// What an item of «Edit» in the menu bar does, by the name the host sends
/// it under: the same action its key takes wherever the focus is — a text
/// field's own, a console's xterm2's. AppKit's responder chain sent the menu
/// to an NSTextView behind the Flutter view, which knows nothing of either:
/// in a console the items did nothing at all.
///
/// Whether anything answered. A name this build does not know, and a focus
/// with no such action, answer nothing.
bool editFromMenu(String action, {BuildContext? context}) {
  final at = context ?? primaryFocus?.context;
  if (at == null) return false;
  const cause = SelectionChangedCause.keyboard;
  final Intent? intent = switch (action) {
    'undo' => const UndoTextIntent(cause),
    'redo' => const RedoTextIntent(cause),
    'cut' => CopySelectionTextIntent.cut(cause),
    'copy' => CopySelectionTextIntent.copy,
    'paste' when Actions.maybeFind<MenuPasteIntent>(at) != null =>
      const MenuPasteIntent(),
    'paste' => const PasteTextIntent(cause),
    'selectAll' => const SelectAllTextIntent(cause),
    // A page that finds, or a console under History, as their ⌘F.
    'find' when Actions.maybeFind<MenuFindIntent>(at) != null =>
      const MenuFindIntent(),
    'find' => const FindInHistoryIntent(),
    'findNext' => const MenuFindStepIntent(forward: true),
    'findPrevious' => const MenuFindStepIntent(forward: false),
    _ => null,
  };
  if (intent == null) return false;
  final found = Actions.maybeFind<Intent>(at, intent: intent);
  if (found == null || !found.isEnabled(intent)) return false;
  Actions.invoke(at, intent);
  return true;
}
