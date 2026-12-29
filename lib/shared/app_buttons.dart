import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../panel/blocks/agent_marks.dart' show SignMotion;
import '../panel/compact_block.dart' show quieted;
import 'button_shape.dart';
import 'window_measure.dart';

// The app's own buttons, the ones Material's theme does not draw: a button on
// a row and in its card, a control on a block's heading, the ground that
// lights a button under the pointer, and a press with the hand over it. Their
// size, corners, tooltip and ground are here, and only here (task 271). Each
// asks for the [Act] its press writes into the journal of the owner's actions
// (task 356), and takes null only where the press is written elsewhere: what
// it calls writes it, or it opens a menu whose items do.

/// How tall a row's action marks are, and therefore how tall every row is, at
/// the window's usual font size ([WindowMeasure]).
const double rowActionHeight = 18;

/// One thing the owner can do to a row. It stands on the row for a button that
/// is always there, and in the row's card, as a sign in a column, for one
/// that appears under the pointer.
///
/// Shared by every block: a button on the row has the pointer already on it,
/// and one in the card is reached along the path that keeps the card open.
/// Sized to [rowActionHeight] so that a row with buttons is exactly as tall as
/// one without, and the list does not jump as the pointer runs down it.
class RowAction extends StatelessWidget {
  /// A button that wears a sign its block draws itself rather than a glyph of
  /// the icon font. Where a press changes what the row is, the sign is the
  /// one the row will wear once it is pressed, so that the row says back what
  /// he did. The last glyph, the hooks' repair, left on 2026-10-14.
  const RowAction.sign({
    super.key,
    required this.sign,
    required this.tooltip,
    required this.act,
    required this.onPressed,
  });

  final Widget sign;

  /// What the press does, in the owner's language, by his word of
  /// 2026-10-19: «давай добавим тултипы ко всем кнопкам в рядах». Required, so
  /// that no button comes to a row without one; the wait is the heading's
  /// [BlockAction]'s, so that a hand running down the rows raises none.
  final String tooltip;

  /// What a press is in the journal ([acted]).
  final Act? act;

  /// What a press does; `null` leaves the button dead, on a row and in a card.
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    if (context.getInheritedWidgetOfExactType<_InCard>() != null) {
      return _cardButton(context);
    }
    final measure = WindowMeasure.of(context);
    return Tooltip(
      message: tooltip,
      child: SizedBox(
        width: measure(22),
        height: measure(rowActionHeight),
        child: IconButton(
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(),
          style: smallIconButtonStyle,
          iconSize: 14,
          // The row under it does the row's own thing; a press on the button
          // is not a press on the row.
          onPressed: acted(act, onPressed),
          icon: sign,
        ),
      ),
    );
  }

  /// The button as the card shows it: the sign alone, with its word in the
  /// tooltip as on a row. The word left the card on the owner's word of
  /// 2026-10-19, «кнопки без подписей (но с тултипами)»: a column of words
  /// was a wide strip the hand had to cross. The frame it wore for an hour
  /// left the same evening: the line between the column and the facts says
  /// that these are the buttons.
  Widget _cardButton(BuildContext context) {
    final theme = Theme.of(context);
    final resting = onPressed == null;
    final side = Size.square(WindowMeasure.of(context)(_cardButtonSize));
    // The sign at rest is drawn faint rather than in the disabled colour: a
    // sign that brings its own, as the red bin does, would keep it.
    final sign = IconTheme.merge(
      data: IconThemeData(size: 14, color: theme.colorScheme.onSurfaceVariant),
      child: this.sign,
    );
    return Tooltip(
      message: tooltip,
      child: IconButton(
        onPressed: acted(act, onPressed),
        iconSize: 14,
        style: IconButton.styleFrom(
          foregroundColor: theme.colorScheme.onSurfaceVariant,
          padding: EdgeInsets.zero,
          minimumSize: side,
          fixedSize: side,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.compact,
        ),
        icon: resting ? Opacity(opacity: _resting, child: sign) : sign,
      ),
    );
  }
}

/// How strongly the sign of a button in a card is drawn while it rests: the
/// strength Material gives what is disabled.
const _resting = 0.38;

/// How wide and tall a button in a card stands: larger than one on a row,
/// which keeps to the row's height, so that the hand has a target worth
/// aiming at.
const _cardButtonSize = 26.0;

/// Lays the buttons of a row out in the panel's card: one column, along the
/// card's edge that faces the side, each right under the one before — four
/// points apart until the owner's word of 2026-10-23, «в карточках сделаем
/// кнопки ближе друг к другу. можно, думаю, вообще убрать расстояние между
/// ними».
///
/// The mark that tells a [RowAction] it is in a card rather than on a row.
class CardActions extends StatelessWidget {
  const CardActions({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return _InCard(
      // Still, whatever the row's own sign does: a button says what a press
      // does, and one that blinks only draws the eye from the words.
      child: SignMotion.still(
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Column(mainAxisSize: MainAxisSize.min, children: children),
        ),
      ),
    );
  }
}

class _InCard extends InheritedWidget {
  const _InCard({required super.child});

  @override
  bool updateShouldNotify(_InCard oldWidget) => false;
}

/// The colour of a control on a block's heading: the heading's words where
/// it stands on a section's band ([HeadingWords]), quiet otherwise. A
/// control of words, not only a sign, wears it too.
Color? blockActionColour(BuildContext context) =>
    HeadingWords.of(context) ??
    quieted(Theme.of(context), Theme.of(context).textTheme.labelSmall)?.color;

/// A control on a block's heading: quiet, small, and the same size whichever way
/// it points, so the heading does not move when it is pressed.
///
/// Its own widget rather than a [RowAction]: that one is sized to a row of the
/// list, and a button that tall in a heading would push the whole block down by
/// as much as it has of its own.
class BlockAction extends StatelessWidget {
  const BlockAction({
    super.key,
    required IconData this.icon,
    required this.tooltip,
    required this.act,
    required this.onPressed,
  }) : sign = null,
       count = null,
       toggle = null;

  /// A control that wears a sign its block draws itself rather than a glyph
  /// of the icon font. The sign takes its colour and size from the icon theme
  /// the control puts around it, as a glyph would.
  const BlockAction.sign({
    super.key,
    required Widget this.sign,
    required this.tooltip,
    required this.act,
    required this.onPressed,
    this.count,
    this.toggle,
  }) : icon = null;

  /// The cell every control takes, whatever its sign, at the window's usual
  /// font size; one with a [count] is as wide as the two need.
  static const size = Size(18, 14);

  final IconData? icon;
  final Widget? sign;

  /// A number beside the sign, in the colour of a sign lit: how many tasks
  /// the funnel of In progress hides, whose heading has no room for the
  /// words (task 448). None without it.
  final int? count;

  /// Of a control that turns something on and off, as VoiceOver says it:
  /// what it turns on, and whether it is on. Its [tooltip] says what the next
  /// press does, which changes with it. Null for one that does not.
  final ({String name, bool on})? toggle;

  /// What the press does, in the owner's language: the icon is 12 points, and
  /// twelve points of arrow cannot say «half the height» on its own.
  final String tooltip;

  /// What a press is in the journal ([acted]).
  final Act? act;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    // The block behind it opens a section; a press on the button is not a
    // press on the block.
    final theme = Theme.of(context);
    final glyph = sign ?? Icon(icon);
    return SmallButton(
      size: count == null ? size : null,
      tooltip: tooltip,
      toggle: toggle,
      act: act,
      onPressed: onPressed,
      child: IconTheme(
        data: IconThemeData(size: 12, color: blockActionColour(context)),
        child: count == null
            ? Center(child: glyph)
            : SizedBox(
                height: WindowMeasure.of(context)(size.height),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 2,
                    children: [
                      glyph,
                      Text(
                        '$count',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.primary,
                          height: 1,
                          letterSpacing: 0,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}

/// A small button of ink: [child] in a cell of [size], or as large as it is
/// with none, the ink in
/// [smallButtonCorners], and its [tooltip]. A
/// control on a heading is one ([BlockAction]); a sign on a tracker's row
/// that a press opens is another.
class SmallButton extends StatelessWidget {
  const SmallButton({
    super.key,
    required this.size,
    required this.tooltip,
    required this.act,
    required this.onPressed,
    required this.child,
    this.toggle,
  });

  /// The cell at the window's usual font size; it grows with it.
  final Size? size;
  final String tooltip;

  /// [BlockAction.toggle].
  final ({String name, bool on})? toggle;

  /// What a press is in the journal ([acted]).
  final Act? act;
  final VoidCallback? onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final toggle = this.toggle;
    final measure = WindowMeasure.of(context);
    final button = Tooltip(
      message: tooltip,
      excludeFromSemantics: toggle != null,
      child: InkWell(
        onTap: acted(act, onPressed),
        borderRadius: smallButtonCorners,
        child: switch (size) {
          null => child,
          final size => SizedBox(
            width: measure(size.width),
            height: measure(size.height),
            child: child,
          ),
        },
      ),
    );
    return toggle == null
        ? button
        : MergeSemantics(
            // No `button`: of a node that is both, Flutter tells macOS the
            // button alone, and VoiceOver hears no state (task 513).
            child: Semantics(
              label: toggle.name,
              toggled: toggle.on,
              child: button,
            ),
          );
  }
}

/// A button of the rows on a ground of its own while the pointer is on it:
/// the owner's word of 2026-11-02, «в ToDo выделяй кнопки при наведении».
/// The ink of the button's own [InkWell] is drawn on the [Material] under
/// the rows, and the ground of a lit row and of its tab hides it; this one
/// stands over them. The button at the end of a session's heading under its
/// console wears it too: «у нас уже много кнопок. не изобретай новую. возьми
/// пример в карточках или на ручке задач ToDo» (the owner, 2026-11-07).
class HoverGround extends StatefulWidget {
  const HoverGround({super.key, required this.child});

  final Widget child;

  /// The ground's colour: the words' a little stronger than the lit row's,
  /// so that it shows on the tab too.
  static Color colour(ThemeData theme) =>
      theme.colorScheme.onSurface.withValues(alpha: 0.14);

  @override
  State<HoverGround> createState() => _HoverGroundState();
}

class _HoverGroundState extends State<HoverGround> {
  var _over = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => _over = true),
    onExit: (_) => setState(() => _over = false),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: _over ? HoverGround.colour(Theme.of(context)) : null,
        borderRadius: smallButtonCorners,
      ),
      child: widget.child,
    ),
  );
}

/// The colour of the words of a section's heading, which the controls on it
/// wear too: the owner's word of 2026-10-21, «кнопки в заголовке раздела
/// такого же цвета, как текст заголовка». A sign given a colour of its own,
/// the circle and the set under it, keeps it.
class HeadingWords extends InheritedWidget {
  const HeadingWords({super.key, required this.color, required super.child});

  final Color? color;

  static Color? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<HeadingWords>()?.color;

  @override
  bool updateShouldNotify(HeadingWords old) => old.color != color;
}

/// A press with the hand over it and nothing drawn: no ink, no ground, the
/// [child] all there is to see, as the chevron that folds a heading or the
/// box of a task. The whole of its box takes the press, the air around a
/// small sign too. With no [onPressed] it takes none, and the pointer keeps
/// the cursor of what is under it.
class PlainPress extends StatelessWidget {
  const PlainPress({
    super.key,
    required this.act,
    required this.onPressed,
    required this.child,
  });

  /// What a press is in the journal ([acted]).
  final Act? act;
  final VoidCallback? onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: onPressed == null ? MouseCursor.defer : SystemMouseCursors.click,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: acted(act, onPressed),
      child: child,
    ),
  );
}
