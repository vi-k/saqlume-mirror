import 'package:flutter/widgets.dart';

import '../console/console_keys.dart' show FindInHistoryIntent;
import '../markdown/md_find_bar.dart' show MenuFindIntent, MenuFindStepIntent;

/// «Edit → Paste» where the focus is in a view that pastes its own way: an
/// agent's console pastes as its Command-V does, a picture included. Found
/// before [PasteTextIntent], which xterm2 answers with the text alone.
class MenuPasteIntent extends Intent {
  const MenuPasteIntent();
}

/// «Edit → Copy» where something other than the focus's own words may be
/// chosen: a table's cells, a page, a console's summary. Answers whether it
/// copied, and asks on up as Command-C itself goes up from the focus. Not
/// [CopySelectionTextIntent]: a field under one of these would hand it its
/// own copy, a text field's actions being overridable.
class MenuCopyIntent extends Intent {
  const MenuCopyIntent();
}

/// «Edit → Select All» of a page that takes Command-A by itself, as
/// [MenuCopyIntent].
class MenuSelectAllIntent extends Intent {
  const MenuSelectAllIntent();
}

/// Asks [intent] of each [Actions] over [at], the nearest first, until one
/// answers true.
bool _answeredOver(BuildContext at, Intent intent) {
  var answered = false;
  at.visitAncestorElements((element) {
    if (element.widget case Actions(:final actions)) {
      final action = actions[intent.runtimeType];
      answered =
          action != null &&
          Actions.of(element).invokeAction(action, intent, element) == true;
    }
    return !answered;
  });
  return answered;
}

/// Whether [action] copies what a text field that has the focus has chosen:
/// its Command-C is its own before it goes up, and the page's words chosen
/// round it stay (the review of task 488).
bool _copiesOwn(BuildContext at, String action) =>
    action == 'copy' &&
    switch (at.findAncestorStateOfType<EditableTextState>()) {
      final field? => !field.textEditingValue.selection.isCollapsed,
      null => false,
    };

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
  final over = switch (action) {
    'copy' => const MenuCopyIntent(),
    'selectAll' => const MenuSelectAllIntent(),
    _ => null,
  };
  if (over != null && !_copiesOwn(at, action) && _answeredOver(at, over)) {
    return true;
  }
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
