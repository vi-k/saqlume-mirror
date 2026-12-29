import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../l10n/app_localizations.dart';
import '../panel/compact_block.dart' show HoverGround;
import '../shared/row_parts.dart';
import '../shared/window_measure.dart';
import 'held_view.dart';

/// The button of the views of the tasks held and in progress (task 237), in
/// the bar of tabs over them and on an epic's tab: its sign draws the view it
/// goes to — a list for the compact one, a grid for the line, the lines for
/// the full one — and the pointer over it names it; a press goes there, round
/// [views] ([HeldView.after]). In
/// [colour]: its epic's words on its band, the quiet text elsewhere. The hand
/// over it, and the ground the window's small buttons wear under the pointer
/// ([HoverGround]) while it takes a press: «под указателем подсвечена» (the
/// design of task 261).
class HeldViewButton extends StatelessWidget {
  const HeldViewButton({
    super.key,
    required this.view,
    required this.views,
    required this.colour,
    this.onView,
  });

  final HeldView view;

  /// The views of the place it stands in: [HeldView.ofProject] or
  /// [HeldView.ofSession].
  final List<HeldView> views;
  final Color colour;
  final ValueChanged<HeldView>? onView;

  /// The sign of the button that goes to [next].
  static IconData signOf(HeldView next) => switch (next) {
    HeldView.full => Icons.menu,
    HeldView.compact => Icons.format_list_bulleted,
    HeldView.line => Icons.apps,
  };

  /// What the pointer over the button that goes to [next] says.
  static String tipOf(AppLocalizations words, HeldView next) => switch (next) {
    HeldView.full => words.heldViewFull,
    HeldView.compact => words.heldViewCompact,
    HeldView.line => words.heldViewLine,
  };

  @override
  Widget build(BuildContext context) {
    final next = view.after(views);
    final tip = tipOf(AppLocalizations.of(context)!, next);
    final pressed = onView;
    final VoidCallback? press = pressed == null
        ? null
        : acted(
            Act(
              OwnerAction.conversationView,
              what: ActOf.heldItem,
              to: next,
            ),
            () => pressed(next),
          );
    final sign = SizedBox.square(
      dimension: WindowMeasure.of(context)(rowMarkWidth),
      child: Icon(signOf(next), size: 15, color: colour),
    );
    // Speech says the tip and presses it as a pointer does: the press of
    // what it holds goes with what that says (finding 3 of the review of
    // task 237).
    return SelectionContainer.disabled(
      child: Tooltip(
        message: tip,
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
