import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../l10n/app_localizations.dart';
import '../panel/compact_block.dart' show HoverGround;
import '../todo/todo_row_parts.dart' show todoMarkWidth;
import 'held_view.dart';

/// The button of the views of the tasks held and in progress (task 237), in
/// the bar of tabs over them and on an epic's tab: its sign draws the view it
/// goes to — from the full one a list, from the compact one the lines — and
/// the pointer over it names it; a press goes there ([HeldView.next]). In
/// [colour]: its epic's words on its band, the quiet text elsewhere. The hand
/// over it, and the ground the window's small buttons wear under the pointer
/// ([HoverGround]) while it takes a press: «под указателем подсвечена» (the
/// design of task 261).
class HeldViewButton extends StatelessWidget {
  const HeldViewButton({
    super.key,
    required this.view,
    required this.colour,
    this.onView,
  });

  final HeldView view;
  final Color colour;
  final ValueChanged<HeldView>? onView;

  /// The sign of the view [view] goes to.
  static IconData signOf(HeldView view) => switch (view) {
    HeldView.full => Icons.format_list_bulleted,
    HeldView.compact => Icons.menu,
  };

  /// What the pointer over the button says in [view]: the view it goes to.
  static String tipOf(AppLocalizations words, HeldView view) =>
      switch (view.next) {
        HeldView.full => words.heldViewFull,
        HeldView.compact => words.heldViewCompact,
      };

  @override
  Widget build(BuildContext context) {
    final tip = tipOf(AppLocalizations.of(context)!, view);
    final pressed = onView;
    final VoidCallback? press = pressed == null
        ? null
        : acted(
            Act(
              OwnerAction.conversationView,
              what: ActOf.heldItem,
              to: view.next,
            ),
            () => pressed(view.next),
          );
    final sign = SizedBox.square(
      dimension: todoMarkWidth,
      child: Icon(signOf(view), size: 15, color: colour),
    );
    // Speech says the tip and presses it as a pointer does: the press of
    // what it holds goes with what that says (finding 3 of the review of
    // task 237).
    return SelectionContainer.disabled(
      child: Tooltip(
        message: tip,
        waitDuration: const Duration(milliseconds: 400),
        child: Semantics(
          button: true,
          label: tip,
          onTap: press,
          excludeSemantics: true,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: press,
              child: press == null ? sign : HoverGround(child: sign),
            ),
          ),
        ),
      ),
    );
  }
}
