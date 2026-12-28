import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/app_buttons.dart';
import '../palette_strip.dart';
import 'agent_marks.dart';
import 'section_colours.dart';

/// The circle in the card of the section [id], in the section's colour
/// [paint]: filled when the owner chose it, a ring when he did not. A press
/// opens the set ([sectionPalette]) in the card, and a second one closes it.
Widget sectionColourAction(
  BuildContext context, {
  required String id,
  required SectionPaint? paint,
  required VoidCallback onPressed,
}) => RowAction.sign(
  key: Key('section-colour-$id'),
  sign: AgentMark(
    paint?.byOwner ?? false ? AgentSign.swatch : AgentSign.swatchRing,
    color: (paint ?? defaultSectionPaint).colour(Theme.of(context).brightness),
  ),
  tooltip: AppLocalizations.of(context)!.compactSectionColour,
  act: null,
  onPressed: onPressed,
);

/// The set of colours in the card of the section [id]: a disc for each, a ring
/// for the one it shows, and «↺» while the colour is the owner's, which takes
/// it away — [onPick] with none.
Widget sectionPalette(
  BuildContext context, {
  required String id,
  required SectionPaint? paint,
  required void Function(SectionHue? hue) onPick,
}) => Padding(
  padding: const EdgeInsets.only(top: 2),
  child: PaletteStrip(
    place: ActOf.section,
    hueKey: (hue) => Key('section-colour-$id-${hue.name}'),
    ringed: paint?.hue,
    onHue: onPick,
    reset: paint?.byOwner ?? false
        ? (
            key: Key('section-colour-reset-$id'),
            tooltip: AppLocalizations.of(context)!.compactSectionColourReset,
            onPressed: acted(
              const Act(
                OwnerAction.colourChoice,
                place: ActOf.section,
                on: false,
              ),
              () => onPick(null),
            )!,
          )
        : null,
  ),
);
