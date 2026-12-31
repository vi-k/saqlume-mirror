import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../markdown/md_glyphs.dart' show timeColour;
import '../panel/blocks/agents_block.dart' show markCalling;
import '../panel/blocks/section_colours.dart';
import '../panel/compact_block.dart' show loudIn;
import '../shared/cut_line.dart';
import 'tracker_model.dart';
import 'tracker_pill.dart' show trackerPillInk;
import 'tracker_row_parts.dart' show trackerGlyph, trackerQuiet;
import 'tracker_stage_actions.dart' show trackerStageOf;
import 'tracker_stage_card.dart' show trackerStagePlate, trackerStageWords;
import 'tracker_stage_strip.dart';

// The stages of an item a session holds, as the Conversation's header draws
// them on its plate (task 237): a pill each in the full view, a cell each in
// the compact one, the stage now alone in a line. «этапы — плашками, как
// состояние на панели» (the owner, 2026-12-09). Which stage is which is
// [trackerStageStates]'s; the counts are [trackerLimitCounts]'. A task's
// tab draws its stages as these pills too (task 261): the strip of words
// on the console's grid it drew them with is gone.

/// The colours of the stages of an item of [paint], its block's
/// (`blockPaint`), drawn on [plate] ([trackerStageInks]).
@immutable
final class TrackerStageInks {
  const TrackerStageInks({
    required this.passed,
    required this.words,
    required this.quiet,
    required this.tick,
    required this.cross,
    required this.now,
    required this.calling,
    required this.ahead,
    required this.theme,
  });

  /// The fill of a stage passed or skipped: the block's colour at 30 % over
  /// the plate.
  final Color passed;

  /// The words of a stage passed: the theme's text leaning to the plate's
  /// colour, as a row's name in its section ([loudIn], task 265).
  final Color words;

  /// The words of a stage skipped, struck out: the theme's text made quiet
  /// as History's times are ([timeColour]), leaning to the plate's colour
  /// as all that is quiet on it ([trackerQuiet], task 265). From the time
  /// colour, not the quiet words' grey: the name lies on the fill of a
  /// passed stage, where that grey sank in the light theme.
  final Color quiet;

  /// The tick of a stage passed, the palette's green, and the cross of one
  /// skipped, its red: «галочку выполнения этапа сделать зелёной (из
  /// палитры), а отменённым этапам добавь красный (из палитры) крестик»
  /// (the owner's task 89).
  final Color tick;
  final Color cross;

  /// The fill of the stage now: the block's words, as a pill of the panel
  /// is the colour of its state.
  final Color now;

  /// The fill of the stage now of an item that waits for the owner: on
  /// review not accepted, stopped at a limit, an epic at a gate.
  final Color calling;

  /// The frame and the words of a stage ahead, not passed, or gone from the
  /// cycle: the block's colour a step on, lighter on the dark ground and
  /// darker on the light, with no fill. «черный цвет для непройденных
  /// этапов - плохо. давай контур» (the owner, 2026-12-09 20:50); a step
  /// on, A1 of the fifth mock, «#237 А1, принимаю» (21:46): the block's
  /// colour itself (A2) sank to 2.75 on the grey in the dark theme.
  final Color ahead;

  final ThemeData theme;

  /// The fill of the stage now, [calling] when the item waits for the
  /// owner.
  Color fillNow({required bool calling}) => calling ? this.calling : now;

  /// The words on the stage now: of the theme's two inks, the one further
  /// from its fill ([trackerPillInk]).
  Color inkNow({required bool calling}) =>
      trackerPillInk(theme, fillNow(calling: calling));
}

/// The colours of the stages of an item of [paint] on [plate], as the
/// Conversation's header draws them (task 237), one for the pills, the
/// cells and the stage now alike.
TrackerStageInks trackerStageInks(
  ThemeData theme,
  SectionPaint paint,
  Color plate,
) {
  final brightness = theme.brightness;
  final colour = paint.colour(brightness);
  final small = theme.textTheme.bodySmall;
  return TrackerStageInks(
    passed: Color.alphaBlend(colour.withValues(alpha: 0.3), plate),
    words: loudIn(theme, small, colour)!.color!,
    quiet: trackerQuiet(
      theme,
      colour,
      from: timeColour(brightness, theme.colorScheme.onSurface),
    ),
    tick: sectionHueColour(SectionHue.green, brightness),
    cross: sectionHueColour(SectionHue.red, brightness),
    now: paint.words(brightness),
    calling: markCalling(brightness),
    ahead: SectionPaint(
      hue: paint.hue,
      step: paint.step + 1,
      byOwner: paint.byOwner,
    ).colour(brightness),
    theme: theme,
  );
}

/// The room between two pills of stages, along a line and between lines:
/// one, «зазор по горизонтали и по вертикали один — 4 точки» (the owner,
/// 2026-12-09 16:08).
const double trackerStageGap = 4;

/// The size of the stages' type on a plate, of their pills and of the
/// tasks closed, as the sixth mock the owner took sets it.
const double trackerStageSize = 11.5;

/// The size of the stage now named after the cells of the compact view and
/// on a task's plate in a line, half a point over the pills', as the mock
/// sets it.
const double trackerStageNowSize = 12;

/// The type of the Conversation's header at [size] in the panel's face:
/// the line's height the face's own and no spacing between the letters, as
/// the mock sets its words (task 237). The theme's small type spaced them
/// by 0.4 and stood its lines 1.33 high.
TextStyle trackerPlateType(ThemeData theme, double size) {
  final small = theme.textTheme.bodySmall ?? const TextStyle();
  return TextStyle(
    inherit: false,
    color: small.color,
    fontFamily: small.fontFamily,
    fontFamilyFallback: small.fontFamilyFallback,
    fontSize: size,
    fontWeight: small.fontWeight ?? FontWeight.w400,
    textBaseline: small.textBaseline ?? TextBaseline.alphabetic,
    leadingDistribution: small.leadingDistribution,
    locale: small.locale,
  );
}

/// The type of the stages on a plate: [trackerStageSize], lines a quarter
/// higher than the type, no spacing between the letters, as the mock has
/// them.
TextStyle trackerStageStyle(ThemeData theme) =>
    trackerPlateType(theme, trackerStageSize).copyWith(height: 1.25);

/// The stage [item] stands at in [cycle], none when it stands at none of
/// them ([trackerStageStates]).
TrackerStageMark? trackerStageNow(
  List<TrackerStageMark> cycle,
  TrackerItem item,
) {
  final states = trackerStageStates(cycle, item);
  for (final (index, stage) in cycle.indexed) {
    if (states[index] == TrackerStageState.current) return stage;
  }
  return null;
}

const _pillPadding = EdgeInsets.fromLTRB(6, 1.5, 6, 1.5);
const _signedPadding = EdgeInsets.fromLTRB(4, 1.5, 6, 1.5);
const _radius = BorderRadius.all(Radius.circular(3));

/// No border to see, a border all the same: a pill with a frame and one
/// without are as high and as wide.
const _unseen = Color(0x00000000);

/// The stages of [item]'s [cycle] in the full view of the Conversation's
/// header, a pill each with its name, wrapping whole, [trackerStageGap]
/// apart both ways: passed with a tick, skipped struck out with a cross and
/// why over it ([reasons]), not passed in a dashed line with why over it,
/// the stage now solid and bold, with its counts in it, those ahead in a
/// contour; a key of the item's the cycle no longer has first, as one
/// ahead, with that said over it. Each pill keyed `<keyPrefix>-<id>`.
class TrackerStagePills extends StatelessWidget {
  const TrackerStagePills({
    super.key,
    required this.cycle,
    required this.item,
    required this.paint,
    required this.plate,
    required this.keyPrefix,
    this.reasons = const {},
    this.calling = false,
  });

  final List<TrackerStageMark> cycle;
  final TrackerItem item;

  /// The paint of the block the item stands in.
  final SectionPaint paint;

  /// What the pills stand on: the item's plate, or an epic's ground.
  final Color plate;

  final String keyPrefix;

  /// Why a session skipped a stage, by its key ([TrackerTask.skipReasons]).
  final Map<String, String> reasons;

  /// Whether the item waits for the owner: its stage now in the calling
  /// colour.
  final bool calling;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final words = AppLocalizations.of(context)!;
    final inks = trackerStageInks(theme, paint, plate);
    final style = trackerStageStyle(theme);
    final states = trackerStageStates(cycle, item);
    final key = trackerStageOf(item);
    final gone = key != null && !cycle.any((stage) => stage.id == key);

    Widget contour(
      String id,
      String name, {
      String? tip,
      bool dashed = false,
    }) => trackerStagePlate(
      context,
      id,
      tip,
      Container(
        key: ValueKey('$keyPrefix-$id'),
        padding: _pillPadding,
        decoration: BoxDecoration(
          borderRadius: _radius,
          border: Border.all(color: inks.ahead),
        ),
        child: Text(
          name,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: style.copyWith(
            color: inks.ahead,
            decoration: dashed ? TextDecoration.underline : null,
            decorationStyle: dashed ? TextDecorationStyle.dashed : null,
            decorationColor: dashed ? inks.ahead : null,
          ),
        ),
      ),
    );

    Widget signed(
      String id,
      String name, {
      required bool skipped,
      String? tip,
    }) => trackerStagePlate(
      context,
      id,
      tip,
      Container(
        key: ValueKey('$keyPrefix-$id'),
        padding: _signedPadding,
        decoration: BoxDecoration(
          color: inks.passed,
          borderRadius: _radius,
          border: Border.all(color: _unseen),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              skipped ? '✗' : trackerGlyph(TrackerStatus.done),
              key: ValueKey('$keyPrefix-$id-${skipped ? 'cross' : 'tick'}'),
              maxLines: 1,
              softWrap: false,
              style: style.copyWith(color: skipped ? inks.cross : inks.tick),
            ),
            const SizedBox(width: 3),
            Flexible(
              child: Text(
                name,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: skipped
                    ? style.copyWith(
                        color: inks.quiet,
                        decoration: TextDecoration.lineThrough,
                        decorationColor: inks.quiet,
                      )
                    : style.copyWith(color: inks.words),
              ),
            ),
          ],
        ),
      ),
    );

    return Wrap(
      spacing: trackerStageGap,
      runSpacing: trackerStageGap,
      children: [
        if (gone) contour(key, key, tip: words.trackerStageGone(key)),
        for (final (index, stage) in cycle.indexed)
          switch (states[index]) {
            TrackerStageState.passed => signed(
              stage.id,
              stage.name,
              skipped: false,
            ),
            TrackerStageState.skipped => signed(
              stage.id,
              stage.name,
              skipped: true,
              tip: switch (reasons[stage.id]) {
                final reason? => words.trackerStageSkippedTip(reason),
                null => null,
              },
            ),
            TrackerStageState.missed => contour(
              stage.id,
              stage.name,
              tip: words.trackerStageMissedTip,
              dashed: true,
            ),
            TrackerStageState.current => TrackerStageNow(
              key: ValueKey('$keyPrefix-${stage.id}'),
              cycle: cycle,
              item: item,
              paint: paint,
              plate: plate,
              calling: calling,
              counts: true,
            ),
            TrackerStageState.ahead => contour(stage.id, stage.name),
          },
      ],
    );
  }
}

/// The pill of the stage [item] stands at in [cycle], solid in its block's
/// words or, while it waits for the owner ([calling]), in the calling
/// colour, its name bold, with its [counts] after it in plain type and
/// quieter ([countsAlpha]): the stage now of the full view, a plate among
/// the others' ([trackerStagePlate]), and the one on an epic's band in the
/// other two, alone there ([trackerStageWords]). Nothing when it stands at
/// none.
class TrackerStageNow extends StatelessWidget {
  const TrackerStageNow({
    super.key,
    required this.cycle,
    required this.item,
    required this.paint,
    required this.plate,
    this.calling = false,
    this.counts = false,
  });

  final List<TrackerStageMark> cycle;
  final TrackerItem item;
  final SectionPaint paint;
  final Color plate;
  final bool calling;

  /// Whether its counts of rounds and time follow its name, as they do
  /// among the other stages of the full view; alone it has none.
  final bool counts;

  /// How much of its words' ink its counts wear: the mock's 72 %, so that
  /// they do not vie with the stage's name.
  static const countsAlpha = 0.72;

  @override
  Widget build(BuildContext context) {
    final stage = trackerStageNow(cycle, item);
    if (stage == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final inks = trackerStageInks(theme, paint, plate);
    final style = trackerStageStyle(theme);
    final ink = inks.inkNow(calling: calling);
    final said = counts
        ? trackerLimitCounts(AppLocalizations.of(context)!, stage, item)
        : null;
    final pill = Container(
      padding: _pillPadding,
      decoration: BoxDecoration(
        color: inks.fillNow(calling: calling),
        borderRadius: _radius,
        border: Border.all(color: _unseen),
      ),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: stage.name,
              style: style.copyWith(color: ink, fontWeight: FontWeight.w600),
            ),
            if (said != null)
              TextSpan(
                text: ' · $said',
                style: style.copyWith(
                  color: ink.withValues(alpha: countsAlpha),
                ),
              ),
          ],
        ),
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
      ),
    );
    return counts
        ? trackerStagePlate(context, stage.id, null, pill)
        : trackerStageWords(context, pill, cut: false);
  }
}

/// The stages of [item]'s [cycle] in the compact view of the Conversation's
/// header, after its title: a cell each ([cellSize]) — passed with
/// a small tick on the fill of the passed, skipped with a cross, the stage
/// now solid and two cells wide, those ahead and not passed a contour —
/// then the name of the stage now, bold in its fill's colour, and its
/// counts, quiet. Over each cell its stage's name, and why it was skipped.
/// The cells keep together: a line too short for them all takes them whole
/// to the next.
class TrackerStageCells extends StatelessWidget {
  const TrackerStageCells({
    super.key,
    required this.cycle,
    required this.item,
    required this.paint,
    required this.plate,
    required this.keyPrefix,
    this.reasons = const {},
    this.calling = false,
    this.nameStyle,
    this.nameColour,
    this.said,
    this.tipped = false,
  });

  final List<TrackerStageMark> cycle;
  final TrackerItem item;
  final SectionPaint paint;
  final Color plate;
  final String keyPrefix;
  final Map<String, String> reasons;
  final bool calling;

  /// The type of the stage now named after the cells: the compact view's
  /// 12 points without it; a row of the panel gives its own smaller one,
  /// so that the row does not grow (task 245).
  final TextStyle? nameStyle;

  /// The colour of that name: its cell's without it. A release's band gives
  /// its words' own, which the calling colour is too pale on (task 659).
  final Color? nameColour;

  /// What is said right after the name of the stage now, before its counts,
  /// as the review the app runs of it (task 500): in the colour of the
  /// counts, or [Color] when it has one.
  final ({String text, Color? colour})? said;

  /// Whether the words after the cells, cut, are whole in a tooltip.
  final bool tipped;

  /// The room between two cells.
  static const gap = 2.0;

  /// A cell, as the mock draws it: 10 wide and 11 high; the stage now's
  /// two cells and the gap between them.
  static const cellSize = Size(10, 11);

  /// The gap between the cells and the name of the stage now after them.
  static const nameGap = 6.0;

  /// How wide the cells of a cycle of [stages] are with the gap before the
  /// name of the stage now, two cells wide: what is left of them when the
  /// name has no room.
  static double cellsWidth(int stages) =>
      (stages + 1) * cellSize.width + stages * gap + nameGap;

  /// [cells] of a cycle of [stages], cut at the right of a line narrower
  /// than the cells alone.
  static Widget cut(int stages, Widget cells, {Key? key}) => LayoutBuilder(
    key: key,
    builder: (context, constraints) =>
        cellsWidth(stages) <= constraints.maxWidth
        ? cells
        : UnconstrainedBox(
            alignment: Alignment.centerLeft,
            constrainedAxis: Axis.vertical,
            clipBehavior: Clip.hardEdge,
            child: cells,
          ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final words = AppLocalizations.of(context)!;
    final inks = trackerStageInks(theme, paint, plate);
    final style = trackerStageStyle(theme);
    final side = cellSize.height;
    final width = cellSize.width;
    // The stage now after the cells, and its counts: the mock's 12 points.
    final named = nameStyle ?? trackerPlateType(theme, trackerStageNowSize);
    final states = trackerStageStates(cycle, item);
    final now = trackerStageNow(cycle, item);
    final mark = style.copyWith(fontSize: side * 0.7, height: 1);

    Widget cell(TrackerStageMark stage, TrackerStageState state) {
      final (
        Color? fill,
        Color? frame,
        String? sign,
        Color? signColour,
      ) = switch (state) {
        TrackerStageState.passed => (
          inks.passed,
          null,
          trackerGlyph(TrackerStatus.done),
          inks.tick,
        ),
        TrackerStageState.skipped => (inks.passed, null, '✗', inks.cross),
        TrackerStageState.current => (
          inks.fillNow(calling: calling),
          null,
          null,
          null,
        ),
        TrackerStageState.missed ||
        TrackerStageState.ahead => (null, inks.ahead, null, null),
      };
      final tip = switch ((state, reasons[stage.id])) {
        (TrackerStageState.skipped, final reason?) =>
          '${stage.name} · ${words.trackerStageSkippedTip(reason)}',
        (TrackerStageState.missed, _) =>
          '${stage.name} · ${words.trackerStageMissedTip}',
        _ => stage.name,
      };
      return trackerStagePlate(
        context,
        stage.id,
        tip,
        Container(
          key: ValueKey('$keyPrefix-${stage.id}'),
          width: state == TrackerStageState.current ? 2 * width + gap : width,
          height: side,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: fill,
            borderRadius: const BorderRadius.all(Radius.circular(2)),
            border: frame == null ? null : Border.all(color: frame),
          ),
          child: sign == null
              ? null
              : Text(
                  sign,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.clip,
                  style: mark.copyWith(color: signColour),
                ),
        ),
      );
    }

    final counts = now == null ? null : trackerLimitCounts(words, now, item);
    final said = this.said;
    // A stage gone from the cycle has no name here, and what is said of the
    // task is said still.
    final spoken = [
      if (now != null)
        TextSpan(
          text: now.name,
          style: named.copyWith(
            color: nameColour ?? inks.fillNow(calling: calling),
            fontWeight: FontWeight.w600,
          ),
        ),
      if (said != null)
        TextSpan(
          text: said.text,
          style: named.copyWith(color: said.colour ?? inks.quiet),
        ),
      if (counts != null)
        TextSpan(
          text: counts,
          style: named.copyWith(color: inks.quiet),
        ),
    ];
    final line = TextSpan(
      children: [
        for (final (index, span) in spoken.indexed) ...[
          if (index > 0)
            TextSpan(
              text: ' · ',
              style: named.copyWith(color: inks.quiet),
            ),
          span,
        ],
      ],
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (index, stage) in cycle.indexed) ...[
          if (index > 0) const SizedBox(width: gap),
          cell(stage, states[index]),
        ],
        if (spoken.isNotEmpty) ...[
          const SizedBox(width: nameGap),
          Flexible(
            child: tipped
                ? CutLine(
                    line,
                    textKey: ValueKey('$keyPrefix-now'),
                    around: (line, {required cut}) =>
                        trackerStageWords(context, line, cut: cut),
                  )
                : Text.rich(
                    line,
                    key: ValueKey('$keyPrefix-now'),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                  ),
          ),
        ],
      ],
    );
  }
}
