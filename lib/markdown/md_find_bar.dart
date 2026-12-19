import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../core/platform/platform_keys.dart';
import '../l10n/app_localizations.dart';
import '../panel/compact_block.dart' show BlockAction, HoverGround;
import '../panel/search_frame.dart';

/// «Edit → Find → Find…» in the menu bar where the focus is in a page that
/// finds: what its ⌘F does. «пункт "Найти" с ⌘F и ⌘G в меню "Правка"» (the
/// owner, 2026-11-22).
final class MenuFindIntent extends Intent {
  const MenuFindIntent();
}

/// «Find Next» and «Find Previous» there: the page's ⌘G and ⇧⌘G.
final class MenuFindStepIntent extends Intent {
  const MenuFindStepIntent({required this.forward});

  final bool forward;
}

/// The bar over a markdown grid that ⌘F opens ([MdGridView.findable]): the
/// words looked for, which match of how many is shown, the way to the one
/// before and after it, and the cross. Return and ⌘G go to the next match,
/// Shift-Return and ⇧⌘G to the one before, Esc closes the bar, ⌘F takes
/// the words again. Return and Esc are the input method's while it composes.
/// In a bar going [upward] the next match is the one above: ↑ goes to it
/// and ↓ to the one before.
class MdFindBar extends StatelessWidget {
  const MdFindBar({
    super.key,
    required this.query,
    required this.focus,
    required this.count,
    required this.current,
    required this.onNext,
    required this.onPrevious,
    required this.onClose,
    this.upward = false,
  });

  /// Whether the next match is the one above ([MdGridView.findsUp]).
  final bool upward;

  final TextEditingController query;
  final FocusNode focus;

  /// How many matches there are.
  final int count;

  /// The match shown, from 0; null with none.
  final int? current;
  final VoidCallback onNext;
  final VoidCallback onPrevious;
  final VoidCallback onClose;

  /// The bar's height, its line under it with it.
  static const height = 27.0;

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    final key = event.logicalKey;
    final composing =
        query.value.composing.isValid && !query.value.composing.isCollapsed;
    if (primaryHeld(keys) && !otherHeld(keys) && !keys.isAltPressed) {
      if (key == LogicalKeyboardKey.keyG) {
        _step(forward: !keys.isShiftPressed);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyF && !keys.isShiftPressed) {
        query.selection = TextSelection(
          baseOffset: 0,
          extentOffset: query.text.length,
        );
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (composing || keys.isMetaPressed || keys.isControlPressed) {
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      _step(forward: !keys.isShiftPressed);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      act(closedByKey);
      onClose();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// A key that goes to the next match, or the one before: a line of the
  /// journal of its own, as the arrows' press is.
  void _step({required bool forward}) {
    act(steppedByKey(forward: forward));
    forward ? onNext() : onPrevious();
  }

  /// What a key that goes to the next match or the one before writes, here
  /// and in the page under the bar.
  static Act steppedByKey({required bool forward}) => Act(
    OwnerAction.editCommand,
    by: ActBy.key,
    what: forward ? ActOf.findNext : ActOf.findPrevious,
  );

  /// What Esc that closes the bar writes.
  static const closedByKey = Act(
    OwnerAction.searchToggle,
    by: ActBy.key,
    place: ActOf.find,
    on: false,
  );

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final small = theme.textTheme.bodySmall;
    final current = this.current;
    final says = query.text.isEmpty
        ? ''
        : current == null
        ? words.markdownFindNone
        : words.markdownFindCount(current + 1, count);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      ),
      child: SizedBox(
        height: height,
        child: Padding(
          padding: const EdgeInsets.only(left: 8, right: 6, bottom: 1),
          child: Actions(
            // The menu's items while the words looked for have the keys:
            // what their keys do here.
            actions: {
              MenuFindIntent: CallbackAction<MenuFindIntent>(
                onInvoke: (_) => query.selection = TextSelection(
                  baseOffset: 0,
                  extentOffset: query.text.length,
                ),
              ),
              MenuFindStepIntent: CallbackAction<MenuFindStepIntent>(
                onInvoke: (step) => step.forward ? onNext() : onPrevious(),
              ),
            },
            child: Focus(
              onKeyEvent: _key,
              child: Row(
                children: [
                  // The tree's filter's field: SearchFrame.
                  SizedBox(
                    width: 240,
                    child: SearchFrame(
                      key: const ValueKey('markdown-find-frame'),
                      child: TextField(
                        key: const ValueKey('markdown-find-field'),
                        controller: query,
                        focusNode: focus,
                        style: small,
                        maxLines: 1,
                        autocorrect: false,
                        enableSuggestions: false,
                        cursorHeight: SearchFrame.cursorHeight(small),
                        // Return goes to the next match and leaves the words
                        // where they are, the keys still in them.
                        onEditingComplete: () {},
                        decoration: SearchFrame.decoration(
                          hint: words.markdownFind,
                          hintStyle: small?.copyWith(color: theme.hintColor),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      says,
                      key: const ValueKey('markdown-find-count'),
                      style: small?.copyWith(color: theme.hintColor),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  // The arrows point where they go: up is the next match
                  // in a bar that goes upward.
                  HoverGround(
                    child: BlockAction(
                      icon: Icons.keyboard_arrow_up,
                      tooltip: upward
                          ? (keysAreLinux
                                ? words.markdownFindNextLinux
                                : words.markdownFindNext)
                          : (keysAreLinux
                                ? words.markdownFindPreviousLinux
                                : words.markdownFindPrevious),
                      act: Act(
                        OwnerAction.editCommand,
                        what: upward ? ActOf.findNext : ActOf.findPrevious,
                      ),
                      onPressed: upward ? onNext : onPrevious,
                    ),
                  ),
                  HoverGround(
                    child: BlockAction(
                      icon: Icons.keyboard_arrow_down,
                      tooltip: upward
                          ? (keysAreLinux
                                ? words.markdownFindPreviousLinux
                                : words.markdownFindPrevious)
                          : (keysAreLinux
                                ? words.markdownFindNextLinux
                                : words.markdownFindNext),
                      act: Act(
                        OwnerAction.editCommand,
                        what: upward ? ActOf.findPrevious : ActOf.findNext,
                      ),
                      onPressed: upward ? onPrevious : onNext,
                    ),
                  ),
                  const SizedBox(width: 4),
                  HoverGround(
                    child: BlockAction(
                      icon: Icons.close,
                      tooltip: words.markdownFindClose,
                      act: const Act(
                        OwnerAction.searchToggle,
                        place: ActOf.find,
                        on: false,
                      ),
                      onPressed: onClose,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
