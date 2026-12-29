import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../l10n/app_localizations.dart';
import '../shared/button_shape.dart' show smallButtonCorners;
import '../shared/window_measure.dart';
import 'blocks/agent_marks.dart';
import 'blocks/section_colours.dart';
import 'compact_block.dart' show BlockAction;

/// A sign of a [PaletteStrip] beside its colours: the session's robot, the
/// machine's triangle, or «↺» back to the default.
typedef PaletteSign = ({Key key, String tooltip, VoidCallback onPressed});

/// A colour in a [PaletteStrip] that follows something rather than stays:
/// the session's or the machine's. Its [sign], the [colour] it is now, and
/// whether the place wears it ([chosen]).
typedef PaletteSource = ({PaletteSign sign, Color colour, bool chosen});

/// The sections' palette in one strip, as the card of a section of the
/// agents, a handle's menu and a block's card offer it: the session's robot
/// where the place can wear the session's colour, on a ground while it
/// does; a cell to each colour of the first row, the one worn now ringed;
/// and «↺» while the colour is the owner's. Under it the muted row, each
/// colour under its own ([SectionHue.muted]), and the machine's triangle
/// under the robot where the place can wear the machine's colour, on
/// a ground while it does: the column of the colours that follow something.
/// Beside the robot it would make a sixteenth cell, which a card of the full
/// width wraps to a row of its own (the review of 2026-12-03).
///
/// Every cell is a [BlockAction]'s, [BlockAction.size] with a sign
/// of twelve, so that the three strips are of one size by being one strip:
/// «в меню беседы сделать палитру того же размера, как в карточке агентов»
/// (task 54, the owner, 2026-12-01). A narrow card wraps it.
class PaletteStrip extends StatelessWidget {
  const PaletteStrip({
    super.key,
    required this.hueKey,
    required this.ringed,
    required this.onHue,
    this.session,
    this.machine,
    this.reset,
    this.holdsResetPlace = false,
    required this.place,
  });

  /// Whose colour it is, as the journal of the owner's actions says it.
  final Enum place;

  /// The key of [hue]'s cell.
  final Key Function(SectionHue hue) hueKey;

  /// The colour the place wears now, and its default's while the owner chose
  /// none: «текущий цвет, если он по умолчанию, тоже показывать» (task 54).
  /// None while it wears the session's colour or the machine's, which the
  /// sign's ground says: that colour may be any of the palette's.
  final SectionHue? ringed;

  /// A press on [hue]'s cell.
  final void Function(SectionHue hue) onHue;

  /// The session's robot before the colours; none where the place cannot
  /// wear the session's colour.
  final PaletteSource? session;

  /// The machine's triangle ([AgentSign.warning]) under the robot: red,
  /// orange or grey as the machine's state goes. None where the place
  /// cannot wear the machine's colour: every place but the blocks that tell
  /// of the machine.
  final PaletteSource? machine;

  /// «↺» after the colours; none while the place wears its default.
  final PaletteSign? reset;

  /// Whether the place of «↺» is kept empty while there is none: where the
  /// strip sets the width of a card that stays open over a press, so that
  /// the card does not widen under the pointer when «↺» comes, nor narrow
  /// when it goes.
  final bool holdsResetPlace;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    Widget cell(SectionHue hue) => BlockAction.sign(
      key: hueKey(hue),
      sign: AgentMark(
        hue == ringed ? AgentSign.swatchRing : AgentSign.swatch,
        color: sectionHueColour(hue, brightness),
        size: 12,
      ),
      tooltip: words.sectionHueName(hue.name),
      act: Act(OwnerAction.colourChoice, place: place, to: hue),
      onPressed: () => onHue(hue),
    );
    Widget source(PaletteSource source, AgentSign sign) => BlockAction.sign(
      key: source.sign.key,
      sign: SizedBox.expand(
        child: DecoratedBox(
          // The sign chosen stands on a ground, as a colour chosen is ringed.
          decoration: BoxDecoration(
            color: source.chosen ? source.colour.withValues(alpha: 0.25) : null,
            borderRadius: smallButtonCorners,
          ),
          child: Center(child: AgentMark(sign, color: source.colour, size: 12)),
        ),
      ),
      tooltip: source.sign.tooltip,
      act: null,
      onPressed: source.sign.onPressed,
    );
    final measure = WindowMeasure.of(context);
    final empty = SizedBox(
      width: measure(BlockAction.size.width),
      height: measure(BlockAction.size.height),
    );
    final follows = session != null || machine != null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          children: [
            if (session case final session?)
              source(session, AgentSign.robot)
            else if (follows)
              empty,
            for (final hue in SectionHue.values)
              if (!hue.muted) cell(hue),
            if (reset case final reset?)
              BlockAction.sign(
                key: reset.key,
                sign: const AgentMark(AgentSign.undo, size: 12),
                tooltip: reset.tooltip,
                act: null,
                onPressed: reset.onPressed,
              )
            else if (holdsResetPlace)
              empty,
          ],
        ),
        // Each muted colour under its own: the triangle or nothing under the
        // robot, and nothing under grey, which has no muted one.
        Wrap(
          children: [
            if (machine case final machine?)
              source(machine, AgentSign.warning)
            else if (follows)
              empty,
            empty,
            for (final hue in SectionHue.values)
              if (hue.muted) cell(hue),
          ],
        ),
      ],
    );
  }
}
