import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../panel/blocks/agent_marks.dart';
import '../panel/blocks/section_colours.dart' show SectionPaint;
import '../panel/compact_block.dart' show loudIn, tintedGround, tintedOutline;
import 'tracker_model.dart' show TrackerMode;
import 'tracker_pill.dart' show trackerPillInk;
import 'tracker_row_parts.dart' show trackerQuiet;
import 'tracker_stage_pills.dart' show trackerPlateType;

// The bar of properties along the bottom of a plate in a tracker tab's
// heading (task 261): the folder, the tags, the kind, the epic, the
// release, «found in», the mode, each a sign with its value, the value in
// the tip, a press opening the same menu or field as before. «Выбран В ·
// Полоса» (the owner, 2026-12-11 08:53).

/// How high a button of the bar stands.
const trackerBarHeight = 20.0;

/// The size of a value on the bar.
const trackerBarValueSize = 12.0;

/// The colours of a bar on a plate in its block's paint: the plate's
/// [colour], the block's [words], the [loud] words of a row on the plate's
/// ground as the Agents block writes them ([loudIn]) and the plate's
/// [quiet] ones ([trackerQuiet]), the ground of a [field] on it, and the
/// type of a [value].
final class TrackerBarLook {
  TrackerBarLook._({
    required this.colour,
    required this.words,
    required this.loud,
    required this.quiet,
    required this.field,
    required this.value,
  });

  /// The look on a plate in [paint] whose ground lies [depth] steps in
  /// ([tintedGround]).
  factory TrackerBarLook.of(
    ThemeData theme,
    SectionPaint paint, {
    int depth = 0,
  }) {
    final brightness = theme.brightness;
    final colour = paint.colour(brightness);
    final small = theme.textTheme.bodySmall;
    final loud =
        loudIn(theme, small, colour)?.color ?? theme.colorScheme.onSurface;
    return TrackerBarLook._(
      colour: colour,
      words: paint.words(brightness),
      loud: loud,
      quiet: trackerQuiet(theme, colour),
      field: tintedGround(theme, colour, depth: depth + 1),
      value: trackerPlateType(theme, trackerBarValueSize).copyWith(color: loud),
    );
  }

  final Color colour;
  final Color words;
  final Color loud;
  final Color quiet;

  /// The ground of a field the bar opens — the folder's name, the tags — a
  /// step in from the plate's, as a section inside another: the panel's
  /// ground there was a dark square on a coloured plate (task 265).
  final Color field;

  final TextStyle value;
}

/// A button of the bar: [children] in a row [trackerBarHeight] high, lit
/// under the pointer and while [lit], [tip] over it after half a second,
/// ▾ after them when it opens a [menu]. With no [onTap] it takes no press,
/// is never lit and has no ▾: an archived task or another's only shows
/// («Архивная и чужая задача только показывает: без ▾», the design of
/// task 261).
class TrackerBarButton extends StatefulWidget {
  const TrackerBarButton({
    super.key,
    required this.children,
    required this.tip,
    this.menu = false,
    this.lit = false,
    this.onTap,
    this.quiet,
  });

  final List<Widget> children;
  final String tip;
  final bool menu;
  final bool lit;
  final VoidCallback? onTap;

  /// The colour of the ▾.
  final Color? quiet;

  @override
  State<TrackerBarButton> createState() => _TrackerBarButtonState();
}

class _TrackerBarButtonState extends State<TrackerBarButton> {
  var _over = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onTap = widget.onTap;
    final active = onTap != null;
    final lit = active && (widget.lit || _over);
    return Tooltip(
      message: widget.tip,
      waitDuration: const Duration(milliseconds: 500),
      child: Semantics(
        button: active,
        child: MouseRegion(
          cursor: active ? SystemMouseCursors.click : MouseCursor.defer,
          onEnter: (_) => setState(() => _over = true),
          onExit: (_) => setState(() => _over = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Container(
              height: trackerBarHeight,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              decoration: BoxDecoration(
                color: lit
                    ? theme.colorScheme.onSurface.withValues(alpha: 0.10)
                    : null,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ...widget.children,
                  if (widget.menu && active)
                    Icon(Icons.expand_more, size: 12, color: widget.quiet),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The thin line between two groups of the bar, in its [quiet] words.
Widget trackerBarSeparator(Color quiet) => Container(
  width: 1,
  height: 12,
  margin: const EdgeInsets.symmetric(horizontal: 4),
  color: quiet.withValues(alpha: 0.35),
);

/// An epic's diamond on the bar, drawn in [colour]: the face has no ◆ of
/// its own.
class TrackerEpicDiamond extends StatelessWidget {
  const TrackerEpicDiamond({super.key, required this.colour});

  final Color colour;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 10,
    height: 10,
    child: Center(
      child: Transform.rotate(
        angle: 0.785398,
        child: Container(width: 6.5, height: 6.5, color: colour),
      ),
    ),
  );
}

/// The epic's button of the bar: its diamond and number in the epic's
/// colour [epicColour], a grey diamond alone for a task in none; [tip]
/// over it. A press opens [onTap]'s menu.
Widget trackerBarEpicButton({
  Key? key,
  required TrackerBarLook look,
  required int? epic,
  required Color? epicColour,
  required String tip,
  VoidCallback? onTap,
  bool lit = false,
}) {
  final colour = epic == null ? look.quiet : (epicColour ?? look.words);
  return TrackerBarButton(
    key: key,
    tip: tip,
    menu: true,
    quiet: look.quiet,
    lit: lit,
    onTap: onTap,
    children: [
      TrackerEpicDiamond(colour: colour),
      if (epic != null) ...[
        const SizedBox(width: 3),
        Text(
          '$epic',
          style: look.value.copyWith(
            color: colour,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    ],
  );
}

/// A release's [name] on the bar: up to 200 pt (130 in a [narrow] tab)
/// with an ellipsis, as the folder's; the tip says it whole (the review of
/// task 261, finding 1).
Widget _releaseName(TrackerBarLook look, String name, {required bool narrow}) =>
    ConstrainedBox(
      constraints: BoxConstraints(maxWidth: narrow ? 130 : 200),
      child: Text(
        name,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
        style: look.value,
      ),
    );

/// The release's button of the bar: a rocket and the release's [name],
/// the rocket alone for the next one; [narrow] in a narrow tab.
Widget trackerBarReleaseButton({
  Key? key,
  required TrackerBarLook look,
  required String? name,
  required String tip,
  VoidCallback? onTap,
  bool lit = false,
  bool narrow = false,
}) => TrackerBarButton(
  key: key,
  tip: tip,
  menu: true,
  quiet: look.quiet,
  lit: lit,
  onTap: onTap,
  children: [
    Icon(Icons.rocket_launch_outlined, size: 12, color: look.quiet),
    if (name != null) ...[
      const SizedBox(width: 3),
      _releaseName(look, name, narrow: narrow),
    ],
  ],
);

/// «Found in release» on the bar: a magnifier and the release's [name],
/// the magnifier alone while none is set; [narrow] in a narrow tab.
Widget trackerBarFoundInButton({
  Key? key,
  required TrackerBarLook look,
  required String? name,
  required String tip,
  VoidCallback? onTap,
  bool lit = false,
  bool narrow = false,
}) => TrackerBarButton(
  key: key,
  tip: tip,
  menu: true,
  quiet: look.quiet,
  lit: lit,
  onTap: onTap,
  children: [
    AgentMark(AgentSign.magnifier, size: 11, color: look.quiet),
    if (name != null) ...[
      const SizedBox(width: 3),
      _releaseName(look, name, narrow: narrow),
    ],
  ],
);

/// The mode on the bar, two segments: with me, a person; on its own, a
/// robot. The one [mode] says filled in the block's words, a press on the
/// other gives it to [onChoose]; with no [onChoose] neither takes a press.
/// Keyed `<keyPrefix>-mode`, the segments `<keyPrefix>-mode-<mode>`.
class TrackerModeToggle extends StatelessWidget {
  const TrackerModeToggle({
    super.key,
    required this.mode,
    required this.look,
    required this.keyPrefix,
    this.onChoose,
  });

  final TrackerMode mode;
  final TrackerBarLook look;
  final String keyPrefix;
  final ValueChanged<TrackerMode>? onChoose;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final fill = look.words;
    final ink = trackerPillInk(theme, fill);
    final choose = onChoose;
    Widget segment(TrackerMode of, AgentSign sign, String tip) {
      final on = of == mode;
      final press = on || choose == null ? null : () => choose(of);
      return Tooltip(
        message: tip,
        waitDuration: const Duration(milliseconds: 500),
        child: Semantics(
          button: press != null,
          selected: on,
          label: tip,
          excludeSemantics: true,
          child: MouseRegion(
            cursor: press == null
                ? MouseCursor.defer
                : SystemMouseCursors.click,
            child: GestureDetector(
              key: ValueKey('$keyPrefix-mode-${of.name}'),
              behavior: HitTestBehavior.opaque,
              onTap: press,
              child: Container(
                width: 24,
                height: 18,
                alignment: Alignment.center,
                color: on ? fill : null,
                child: AgentMark(sign, size: 11, color: on ? ink : look.quiet),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      key: ValueKey('$keyPrefix-mode'),
      decoration: BoxDecoration(
        border: Border.all(color: tintedOutline(look.colour)),
        borderRadius: BorderRadius.circular(4),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            segment(
              TrackerMode.interactive,
              AgentSign.person,
              words.trackerWorkWithMe,
            ),
            segment(
              TrackerMode.auto,
              AgentSign.robot,
              words.trackerWorkOnItsOwn,
            ),
          ],
        ),
      ),
    );
  }
}
