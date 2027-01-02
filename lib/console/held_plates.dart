import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/model/held_view.dart';
import '../l10n/app_localizations.dart';
import '../panel/block_arrangement.dart' show CompactBlockKind;
import '../panel/block_colour.dart' show blockPaint;
import '../panel/blocks/agent_marks.dart';
import '../panel/blocks/section_colours.dart';
import '../panel/compact_block.dart'
    show headingBand, loudIn, quietIn, smaller, tintedGround, tintedOutline;
import '../shared/app_buttons.dart' show PlainPress;
import '../shared/cut_line.dart';
import '../shared/row_parts.dart';
import '../shared/whole_commands.dart' show wholeCommands;
import '../shared/window_measure.dart';
import '../tracker/tracker_field_line.dart';
import '../tracker/tracker_fields.dart' show TrackerFieldWords;
import '../tracker/tracker_model.dart' show TrackerStatus;
import '../tracker/tracker_review_bar.dart' show trackerReviewRowLine;
import '../tracker/tracker_row_parts.dart'
    show TrackerTypeSign, trackerGlyph, trackerQuiet;
import '../tracker/tracker_stage_card.dart' show trackerStageWords;
import '../tracker/tracker_stage_pills.dart';
import 'session_words.dart';

// The plates the tracker's items are drawn on, one code for the top of a
// session's Conversation (`TrackerBoard`) and the heading of a tracker tab
// (`TrackerTaskView`, task 261): «шапка вкладки и шапка Беседы рисуют
// плашки одним кодом» (the design of task 261). A section in its block's
// colour with a band over it, a task's plate in the full view or the
// compact one, a task in a line, a task closed.

/// An item held with the key its stages are read under: kept while the item
/// is shown, so that a turn of the view moves the reading and does not read
/// the task again (finding 2 of the review of task 237).
typedef HeldKeyed = ({HeldTask task, GlobalKey stages});

/// What [stages] builds ([HeldStages.read]), under [key], which the item
/// keeps in every view: a turn of the view moves its reading, read once,
/// and does not read the task again.
Widget heldReadStages(
  HeldStages stages,
  GlobalKey key,
  Widget Function(Map<String, String> reasons) build,
) => KeyedSubtree(key: key, child: stages.read(build));

/// The type of a plate's number and title: the panel's face at the mock's
/// size ([HeldMeasures.titleSize]).
TextStyle heldTitleStyle(ThemeData theme) =>
    trackerPlateType(theme, HeldMeasures.titleSize);

/// [child], which a press opens [open] by, the hand over it.
Widget heldOpening(VoidCallback open, Widget child) =>
    // The window writes the item down as it opens it.
    PlainPress(act: null, onPressed: open, child: child);

/// An item's number, `#237`, bold (w700, as the mock) in its block's
/// words, with no part in the words chosen; and its title in the text's
/// colour, chosen and copied as words are. Its important fields stand
/// between them ([heldNamed]). On a band its [sign] stands before it, an
/// epic's peak or a release's tag. A title that does not wrap is cut with an
/// ellipsis; one cut with [tipped] says the number and the whole of it in a
/// tooltip. A routine's key, up to 40 letters, is cut too where it and the
/// title do not fit the line, and whole in a tooltip then: it takes what the
/// title leaves, or [_keyShare] of the line, whichever is more (task 613).
Widget heldNumbered(
  HeldTask task, {
  required TextStyle style,
  required Color words,
  required Color text,
  bool wraps = true,
  bool tipped = false,
  AgentSign? sign,
}) {
  Widget row({double? room}) => _numberedRow(
    task,
    style: style,
    words: words,
    text: text,
    wraps: wraps,
    tipped: tipped,
    sign: sign,
    keyRoom: room,
  );
  if (!task.routine) return row();
  return LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final key = cutLineWidth(
        context,
        TextSpan(text: task.ref),
        style: style.copyWith(fontWeight: _numberWeight),
      ).ceilToDouble();
      final title = cutLineWidth(
        context,
        _namedMeasured(context, task),
        style: style,
      ).ceilToDouble();
      final room = math.max(width * _keyShare, width - _numberGap - title);
      return row(room: key > room ? room : null);
    },
  );
}

/// How much of a line a routine's key may take from a title that would fill
/// the rest ([heldNumbered]).
const _keyShare = 0.6;

/// [number], the key of [task], on no more than [room], whole in a tooltip;
/// as it is with none.
Widget _keyCut(HeldTask task, double? room, Widget number) => room == null
    ? number
    : ConstrainedBox(
        constraints: BoxConstraints(maxWidth: room),
        child: Tooltip(message: task.ref, child: number),
      );

/// The row of [heldNumbered]: the number on no more than [keyRoom], cut with
/// an ellipsis and whole in a tooltip, or whole with none.
Widget _numberedRow(
  HeldTask task, {
  required TextStyle style,
  required Color words,
  required Color text,
  required bool wraps,
  required bool tipped,
  required AgentSign? sign,
  required double? keyRoom,
}) => Row(
  mainAxisSize: MainAxisSize.min,
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    // A band has the sign before the number, in the number's colour, where a
    // task wears the sign of its kind (task 245).
    if (sign != null) ...[
      // A line of the title's style high, so that it stands in the middle
      // of the first line and the band keeps its height.
      Text.rich(
        TextSpan(
          children: [
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: AgentMark(
                sign,
                key: ValueKey('held-${task.number}-band-sign'),
                size: _signSize,
                color: words,
              ),
            ),
          ],
        ),
        maxLines: 1,
        style: style,
      ),
      const SizedBox(width: _signGap),
    ],
    SelectionContainer.disabled(
      child: _keyCut(
        task,
        keyRoom,
        Text(
          task.ref,
          key: ValueKey('held-${task.number}-number'),
          maxLines: 1,
          softWrap: false,
          overflow: keyRoom == null ? null : TextOverflow.ellipsis,
          style: style.copyWith(color: words, fontWeight: _numberWeight),
        ),
      ),
    ),
    const SizedBox(width: _numberGap),
    Flexible(
      child: TrackerFieldLinks(
        onAddress: task.onAddress,
        builder: (linked) => tipped
            ? CutLine(
                heldNamed(task, words: words, linked: linked),
                textKey: ValueKey('held-${task.number}'),
                style: style.copyWith(color: text),
                tip: heldWhole(task),
              )
            : Text.rich(
                heldNamed(task, words: words, wraps: wraps, linked: linked),
                key: ValueKey('held-${task.number}'),
                maxLines: wraps ? null : 1,
                overflow: wraps ? null : TextOverflow.ellipsis,
                style: style.copyWith(color: text),
              ),
      ),
    ),
  ],
);

/// What stands after the number of [task]: its important fields in [words],
/// the number's colour, where it has some, then its title: «мне нужно тоже
/// самое и внутри вкладок, на плашках задач» (the owner, 2026-12-28, task
/// 599). One text, so that the title is what an ellipsis takes first and
/// wraps under them. The numbers of the fields that open a page are links by
/// [linked] (task 602), plain without it.
TextSpan heldNamed(
  HeldTask task, {
  Color? words,
  bool wraps = false,
  TrackerFieldLinked? linked,
}) => TextSpan(
  children: [
    if (task.fields case final fields?)
      TextSpan(
        style: TextStyle(color: words),
        children: [
          ...heldFields(fields, linked),
          const TextSpan(text: ' '),
        ],
      ),
    // A command in it whole where it wraps (the owner's task 257).
    TextSpan(text: wraps ? wholeCommands(task.title) : task.title),
  ],
);

/// [heldNamed] as a line of it is measured: with the room of what stands
/// after its links.
TextSpan _namedMeasured(BuildContext context, HeldTask task) => heldNamed(
  task,
  linked: TrackerFieldLinks.measured(context, task.onAddress),
);

/// The values of important [fields] with a space between, their links by
/// [linked]: on a plate and in a heading.
List<InlineSpan> heldFields(
  List<TrackerFieldWords> fields,
  TrackerFieldLinked? linked,
) => [
  for (final (index, (:field, :text)) in fields.indexed) ...[
    if (index > 0) const TextSpan(text: ' '),
    if (field != null && linked != null)
      ...linked(field, text)
    else
      TextSpan(text: text),
  ],
];

/// All that names [task] in words, for a tooltip: its number, its important
/// fields and its title.
String heldWhole(HeldTask task) =>
    [task.ref, ...?task.fields?.map((each) => each.text), task.title].join(' ');

/// The room between an item's number and its title.
const _numberGap = 4.0;

const _numberWeight = FontWeight.w700;

/// The sign on a band before the number, and the room between them.
const _signSize = 11.0;
const _signGap = 5.0;

/// The paint of a plate of [block] standing on what is drawn in [on]: an
/// epic's section, a task's plate; none on the field's ground. Its block's
/// ([blockPaint]); on [on], when its block wears [on]'s paint, that paint a
/// step on, as the Agents block paints a section inside another with no
/// colour of its own ([SectionPaint.nested], `paintSections`). A block of a
/// colour of its own, other than [on]'s, keeps it, as a section the owner
/// coloured does (task 260).
SectionPaint heldPlatePaint(
  BuildContext context,
  CompactBlockKind? block,
  SectionPaint? on,
) {
  final own = blockPaint(context, block);
  return on != null && own == on ? on.nested : own;
}

/// The corners of a plate of no epic, in every view.
const heldPlateRadius = BorderRadius.all(Radius.circular(4));

/// A section's corners, as the Agents block rounds its own.
const heldSectionRadius = 6.0;

/// The corners of a plate [depth] sections in: one on the field's ground
/// its own ([heldPlateRadius]), one inside a section a section's.
BorderRadius heldPlateCorners(int depth) => depth == 0
    ? heldPlateRadius
    : const BorderRadius.all(Radius.circular(heldSectionRadius));

/// The ground of a plate in its block's colour [colour], [depth] sections
/// in — 0 of no epic, 1 in its epic — as the Agents block lays a section
/// that deep ([tintedGround]): «сделай фон задач как у вложенных разделов
/// в агентах» (the owner, 2026-12-10 16:59).
Color heldPlateGround(ThemeData theme, Color colour, int depth) =>
    tintedGround(theme, colour, depth: depth);

/// The line round a plate inside a section, as round a section inside
/// another on the Agents block: its colour [colour] at half
/// ([tintedOutline]), one point wide, a section's corners — «и цвет контура
/// тоже. и в целом сверь цвета. должно быть также у агентов» (the owner,
/// 2026-12-10 16:59). None on the field's ground.
BoxDecoration? heldPlateLine(Color colour, int depth) => depth == 0
    ? null
    : BoxDecoration(
        border: Border.all(color: tintedOutline(colour)),
        borderRadius: heldPlateCorners(depth),
      );

/// The colour of a title on a plate in its block's colour [colour]: the
/// name of a row on a section's ground in the Agents block ([loudIn]) —
/// «цвета текста нужно везде поправить по тому же принципу, как в агентах»
/// (the owner, 2026-12-10 17:00).
Color heldTitleColour(ThemeData theme, Color colour) =>
    loudIn(theme, theme.textTheme.bodySmall, colour)?.color ??
    theme.colorScheme.onSurface;

/// The colours of an epic's or a release's section in its block's paint
/// [paint]: its [ground], its [band] and the [words] on the band.
({Color colour, Color ground, Color band, Color words}) heldSectionColours(
  ThemeData theme,
  SectionPaint paint,
) {
  final brightness = theme.brightness;
  final colour = paint.colour(brightness);
  return (
    colour: colour,
    ground: tintedGround(theme, colour),
    band: headingBand(theme, colour),
    words: paint.words(brightness),
  );
}

/// The measures of the plates of the tracker's items in the centre, one for
/// the top of a session's Conversation, the tab «In progress» and an item's
/// tab.
abstract final class HeldMeasures {
  /// The room between plates, rows and sections, both ways: «зазор по
  /// горизонтали и по вертикали один — 4 точки» (the owner, 2026-12-09).
  static const gap = trackerStageGap;

  /// The most of a plate's first line its state's pill takes: its title
  /// has the rest.
  static const stateShare = 0.4;

  /// The room round the plates in the field, as the sixth mock the owner
  /// took has it (task 237): four points at the sides and over it, two
  /// between it and the session's lines.
  static const inset = EdgeInsets.fromLTRB(4, 4, 4, 2);

  /// The size of a plate's number and title, as the mock sets them.
  static const titleSize = 13.0;

  /// The size of an epic's number and title on its band, as the mock sets
  /// them.
  static const bandTitleSize = 13.5;

  /// How high an epic's band stands, in every view, as the mock has it:
  /// the button on it stays where it is as the views turn.
  static const bandHeight = 26.0;

  /// The room a plate leaves round what it holds, as the mock has it: in
  /// the full view more under its stages than over its title; in the
  /// compact one as much under as over.
  static EdgeInsets platePadding(HeldView view) => view == HeldView.full
      ? const EdgeInsets.fromLTRB(4, 3, 5, 5)
      : const EdgeInsets.fromLTRB(4, 3, 5, 3);

  /// The cell of a task's sign, and the room between it and the number, as
  /// the mock has them.
  static const signCell = Size(rowMarkWidth, 16);
  static const signGap = 3.0;

  /// How far under the top of a plate's first line its state's pill
  /// stands, as the mock has it.
  static const stateTop = 2.0;
}

/// An epic or a release as a project of the Agents block stands: its
/// ground in its block's colour [paint], its [band] over it from edge to
/// edge, rounded as a section is, [bandHeight] high, and [body] under the
/// band, [HeldMeasures.gap] apart and round. The Conversation's section of an
/// epic it holds and the heading of a tracker tab draw it (task 261).
class HeldSection extends StatelessWidget {
  const HeldSection({
    super.key,
    required this.paint,
    required this.band,
    this.body = const [],
    this.sectionKey,
    this.bandKey,
    this.bandHeight = HeldMeasures.bandHeight,
    this.bandPadding = const EdgeInsets.symmetric(horizontal: 6),
    this.onBand,
    this.onPressed,
  });

  final SectionPaint paint;

  /// What the band holds: its number and title, its pill, its progress.
  final Widget band;
  final List<Widget> body;

  /// The keys of its ground and of its band.
  final Key? sectionKey;
  final Key? bandKey;
  final double bandHeight;
  final EdgeInsets bandPadding;

  /// A press anywhere on the band; none where it opens nothing.
  final VoidCallback? onBand;

  /// A press anywhere on the section, for one that holds nothing to open by
  /// itself; none otherwise.
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colours = heldSectionColours(Theme.of(context), paint);
    final band = Container(
      key: bandKey,
      height: WindowMeasure.of(context)(bandHeight),
      padding: bandPadding,
      decoration: BoxDecoration(
        color: colours.band,
        borderRadius: body.isEmpty
            ? BorderRadius.circular(heldSectionRadius)
            : const BorderRadius.vertical(
                top: Radius.circular(heldSectionRadius),
              ),
      ),
      child: this.band,
    );
    final section = DecoratedBox(
      key: sectionKey,
      decoration: BoxDecoration(
        color: colours.ground,
        borderRadius: BorderRadius.circular(heldSectionRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onBand case final open?) heldOpening(open, band) else band,
          if (body.isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(HeldMeasures.gap),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (index, row) in body.indexed) ...[
                    if (index > 0) const SizedBox(height: HeldMeasures.gap),
                    row,
                  ],
                ],
              ),
            ),
        ],
      ),
    );
    return switch (onPressed) {
      final open? => heldOpening(open, section),
      null => section,
    };
  }
}

/// An epic or a release held or in progress, [keyed], as its section
/// ([HeldSection]), on the board of the tab «In progress» and of the top of
/// a session's Conversation (`TrackerBoard`).
///
/// On its band its number and title; in the compact view and in the line its
/// stage now, on no more than [HeldMeasures.stateShare] of the room, the
/// title giving way first, but a release in the compact view all its stages
/// as a task has them ([_CompactLine]): with no tasks under its band the two
/// views were one, «в Компактно у выпуска показывать этапы клетками справа,
/// как у задач» (the owner, 2026-12-31, task 659); [beside]; its state's
/// pill; an epic's progress. Under the band in
/// the full view its stages and what its session does now ([step]), then
/// [rows]. A press on the band, and on the stages and the step under it,
/// opens it; one with no [rows] opens by all of it. Between its tasks
/// nothing is pressed: a miss past a task does not open its epic (task 541).
class HeldItemSection extends StatelessWidget {
  const HeldItemSection(
    this.keyed, {
    super.key,
    required this.paint,
    required this.view,
    this.beside = const [],
    this.step,
    this.rows = const [],
    this.stagesShown = true,
  });

  final HeldKeyed keyed;
  final SectionPaint paint;
  final HeldView view;
  final List<Widget> beside;
  final String? step;
  final List<Widget> rows;

  /// Whether its stages stand on the band in the compact view and the line.
  final bool stagesShown;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final task = keyed.task;
    final n = task.number;
    final colours = heldSectionColours(theme, paint);
    final stages = task.stages;
    final alone = rows.isEmpty;
    final style = trackerPlateType(theme, HeldMeasures.bandTitleSize);
    final sign = switch (task.kind) {
      HeldKind.epic => AgentSign.peak,
      HeldKind.release => AgentSign.tag,
      HeldKind.task => null,
    };
    final cells =
        view == HeldView.compact &&
        task.kind == HeldKind.release &&
        stagesShown &&
        stages != null;
    return HeldSection(
      sectionKey: ValueKey('held-$n-section'),
      bandKey: ValueKey('held-$n-band'),
      paint: paint,
      onBand: alone ? null : task.open,
      onPressed: alone ? task.open : null,
      band: Row(
        children: [
          Expanded(
            child: cells
                ? _CompactLine(
                    keyed,
                    paint: paint,
                    plate: colours.band,
                    text: colours.words,
                    review: null,
                    style: style,
                    sign: sign,
                    // Orange, as a task's that waits, is pale on the band of
                    // the light theme (1.6 to 1.9): the cell and the pill
                    // call, the name is read.
                    stageName: colours.words,
                  )
                : LayoutBuilder(
                    builder: (context, constraints) => Row(
                      children: [
                        Flexible(
                          child: heldNumbered(
                            task,
                            style: style,
                            words: colours.words,
                            text: colours.words,
                            wraps: false,
                            tipped: true,
                            sign: sign,
                          ),
                        ),
                        if (view != HeldView.full &&
                            stagesShown &&
                            stages != null) ...[
                          const SizedBox(width: 6),
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth:
                                  constraints.maxWidth *
                                  HeldMeasures.stateShare,
                            ),
                            child: SelectionContainer.disabled(
                              child: heldReadStages(
                                stages,
                                keyed.stages,
                                (_) => TrackerStageNow(
                                  key: ValueKey('held-$n-now'),
                                  cycle: stages.cycle,
                                  item: stages.item,
                                  paint: paint,
                                  plate: colours.band,
                                  calling: task.calling,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
          ),
          for (final each in beside) ...[
            const SizedBox(width: 8),
            SelectionContainer.disabled(child: each),
          ],
          const SizedBox(width: 8),
          SelectionContainer.disabled(
            child: Semantics(
              key: ValueKey('held-$n-state'),
              label: task.state,
              excludeSemantics: true,
              child: task.pill(colours.colour),
            ),
          ),
          if (task.progress case final progress? when progress.total > 0) ...[
            const SizedBox(width: 8),
            ...heldProgress(
              theme,
              n,
              progress,
              ground: colours.ground,
              words: colours.words,
            ),
          ],
        ],
      ),
      body: [
        if (view == HeldView.full) ...[
          if (stages != null)
            // The heading's second line, pressed as the first (task 541).
            heldOpening(
              task.open,
              SelectionContainer.disabled(
                child: heldReadStages(
                  stages,
                  keyed.stages,
                  (reasons) => TrackerStagePills(
                    key: ValueKey('held-$n-stages'),
                    cycle: stages.cycle,
                    item: stages.item,
                    paint: paint,
                    plate: colours.ground,
                    keyPrefix: 'held-$n-stage',
                    reasons: reasons,
                    calling: task.calling,
                  ),
                ),
              ),
            ),
          if (step case final step?)
            heldOpening(
              task.open,
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: heldStep(theme, n, step, colours.colour),
              ),
            ),
        ],
        ...rows,
      ],
    );
  }
}

/// An epic's progress on its band, as its heading on the panel has it:
/// the mock's bar, four points thick and rounded, the part done in the
/// band's [words] on the section's [ground], and `3/7` after it. Keyed by
/// the epic's number [n].
List<Widget> heldProgress(
  ThemeData theme,
  int n,
  ({int done, int total}) progress, {
  required Color ground,
  required Color words,
}) => [
  Container(
    key: ValueKey('held-$n-progress'),
    width: 40,
    height: 4,
    alignment: Alignment.centerLeft,
    decoration: BoxDecoration(
      color: ground,
      borderRadius: BorderRadius.circular(2),
    ),
    child: FractionallySizedBox(
      key: ValueKey('held-$n-progress-done'),
      widthFactor: (progress.done / progress.total).clamp(0.0, 1.0),
      heightFactor: 1,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: words,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    ),
  ),
  const SizedBox(width: 6),
  SelectionContainer.disabled(
    child: Text(
      '${progress.done}/${progress.total}',
      key: ValueKey('held-$n-count'),
      maxLines: 1,
      softWrap: false,
      style: trackerStageStyle(theme).copyWith(color: words),
    ),
  ),
];

/// The words of what a session does now under the title of what it holds, on
/// a plate or a section in [colour] (task 532): a line, cut where it does
/// not fit and whole in a tooltip then. Never chosen with the words round it:
/// it turns as the session works, and the words chosen would be gone. Keyed
/// by the item's number [n].
Widget heldStep(ThemeData theme, int n, String step, Color colour) =>
    SelectionContainer.disabled(
      child: CutLine(
        TextSpan(text: step),
        textKey: ValueKey('held-$n-step'),
        style: trackerPlateType(
          theme,
          12,
        ).copyWith(color: trackerQuiet(theme, colour)),
      ),
    );

/// A task, in the full view or the compact one, on a plate as the Agents
/// block draws a section [depth] in: of no epic on its block's colour as
/// one at the top; in its epic in the epic's colour a step on
/// ([heldPlatePaint]), its ground a step stronger, a line round it, as a
/// section inside another (task 260). A press anywhere on it opens the
/// task. On it the sign of its kind, which a press turns; its number and
/// title; its state's pill on the right, on no more than [HeldMeasures.stateShare] of
/// the line, in the compact view only when it says more than that it is at
/// work. Under them the review the app runs of it and its stages as pills in
/// the full view; the compact one says all of it in one line
/// ([_CompactLine]).
/// The stages take their colours from the plate.
class HeldTaskPlate extends StatelessWidget {
  const HeldTaskPlate(
    this.keyed, {
    super.key,
    required this.view,
    this.epic,
    this.step,
    this.beside,
  }) : assert(view != HeldView.line, 'a line has HeldLinePlate');

  final HeldKeyed keyed;

  /// [HeldView.full] or [HeldView.compact].
  final HeldView view;

  /// The paint of the epic's section the plate stands in, none of no epic.
  final SectionPaint? epic;

  /// What its session does now, in its own words ([heldStep]), under the
  /// title in the full view alone (task 532).
  final String? step;

  /// What stands before its state's pill: how much waits for the owner's
  /// decision, when it closed (task 532).
  final Widget? beside;

  /// How many sections the plate stands in: 1 in its epic, 0 of none.
  int get depth => epic == null ? 0 : 1;

  @override
  Widget build(BuildContext context) {
    final task = keyed.task;
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final paint = heldPlatePaint(context, task.block, epic);
    final colour = paint.colour(brightness);
    final plate = heldPlateGround(theme, colour, depth);
    final n = task.number;
    final stages = task.stages;
    // The review the app runs of it, as its row says it (task 390): in a
    // word under its title, in the compact view after its stage now.
    final review = switch (AppLocalizations.of(context)) {
      final words? => trackerReviewRowLine(words, stages?.item.reviewRun),
      null => null,
    };
    final first = LayoutBuilder(
      builder: (context, constraints) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SelectionContainer.disabled(
            child: SizedBox.fromSize(
              key: ValueKey('held-$n-sign'),
              size: HeldMeasures.signCell,
              child: TrackerTypeSign(
                type: task.type,
                workflow: task.workflow,
                routine: task.routine,
                routineKind: task.routineKind,
                keyPrefix: 'held-$n-type',
                cell: HeldMeasures.signCell,
              ),
            ),
          ),
          const SizedBox(width: HeldMeasures.signGap),
          Expanded(
            child: view == HeldView.compact
                ? _CompactLine(
                    keyed,
                    paint: paint,
                    plate: plate,
                    text: heldTitleColour(theme, colour),
                    review: review,
                  )
                : Align(
                    alignment: Alignment.topLeft,
                    child: heldNumbered(
                      task,
                      style: heldTitleStyle(theme),
                      words: paint.words(brightness),
                      text: heldTitleColour(theme, colour),
                    ),
                  ),
          ),
          if (beside case final beside?)
            Padding(
              padding: const EdgeInsets.only(
                left: 6,
                top: HeldMeasures.stateTop,
              ),
              child: SelectionContainer.disabled(child: beside),
            ),
          // Two points under the top of the line, as the mock stands it.
          if (view == HeldView.full || !task.plainWork)
            Padding(
              padding: const EdgeInsets.only(
                left: 6,
                top: HeldMeasures.stateTop,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: constraints.maxWidth * HeldMeasures.stateShare,
                ),
                child: SelectionContainer.disabled(
                  child: Align(
                    key: ValueKey('held-$n-state'),
                    alignment: Alignment.topRight,
                    widthFactor: 1,
                    heightFactor: 1,
                    child: Semantics(
                      label: task.state,
                      excludeSemantics: true,
                      child: task.pill(colour),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    final whole = Container(
      key: ValueKey('held-$n-plate'),
      padding: HeldMeasures.platePadding(view),
      decoration: BoxDecoration(
        color: plate,
        borderRadius: heldPlateCorners(depth),
      ),
      // Over the plate, not round it: a line in [Container.decoration]
      // would add its width to the room the plate leaves.
      foregroundDecoration: heldPlateLine(colour, depth),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          first,
          if (view != HeldView.compact && review != null)
            Padding(
              padding: EdgeInsets.only(
                left: HeldMeasures.signCell.width + HeldMeasures.signGap,
                top: 2,
              ),
              // Not chosen, as the stages: it changes under the words chosen
              // while the review goes (task 567).
              child: SelectionContainer.disabled(
                child: Text(
                  review.text,
                  key: ValueKey('held-$n-review'),
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: smaller(theme, theme.textTheme.bodySmall)?.copyWith(
                    color: review.calling
                        ? theme.colorScheme.error
                        : trackerQuiet(theme, colour),
                  ),
                ),
              ),
            ),
          if (view == HeldView.full)
            if (step case final step?)
              Padding(
                padding: EdgeInsets.only(
                  left: HeldMeasures.signCell.width + HeldMeasures.signGap,
                  top: 2,
                ),
                child: heldStep(theme, n, step, colour),
              ),
          if (view == HeldView.full && stages != null) ...[
            const SizedBox(height: HeldMeasures.gap),
            SelectionContainer.disabled(
              child: heldReadStages(
                stages,
                keyed.stages,
                (reasons) => TrackerStagePills(
                  key: ValueKey('held-$n-stages'),
                  cycle: stages.cycle,
                  item: stages.item,
                  paint: paint,
                  plate: plate,
                  keyPrefix: 'held-$n-stage',
                  reasons: reasons,
                  calling: task.calling,
                ),
              ),
            ),
          ],
        ],
      ),
    );
    // By all of it, as its row in the panel (tasks 532 and 541): «чтобы
    // нажатие на плашку задачи или эпика во вкладках в любом месте открывало
    // эпик/задачу» (the owner, 2026-12-26). Its sign's own press stands over
    // this one.
    return heldOpening(task.open, whole);
  }
}

/// What a task's plate, and a release's band, says in the compact view
/// between its sign and its pill, all in one line: «в задачах в режиме
/// компактно можно обрезать название, чтобы всё было одной строкой» (the
/// owner, 2026-12-25, task 500). Its number whole; its title; its stages as cells, the name of the
/// stage now after them, the review the app runs of it and its counts. The
/// title gives way first, to an ellipsis, while the stages take no more
/// than [stagesShare] of the line; then the words after the cells are cut.
/// What is cut is whole in a tooltip. The stages end at the right, whatever
/// the title: «в режиме Компактно давай выравнивать этапы по правому краю»
/// (the owner, 2026-12-29, task 618).
class _CompactLine extends StatelessWidget {
  const _CompactLine(
    this.keyed, {
    required this.paint,
    required this.plate,
    required this.text,
    required this.review,
    this.style,
    this.sign,
    this.stageName,
  });

  final HeldKeyed keyed;
  final SectionPaint paint;
  final Color plate;

  /// The type of the number and the title: a plate's without it.
  final TextStyle? style;

  /// The sign before the number, a band's ([heldNumbered]).
  final AgentSign? sign;

  /// The colour of the name of the stage now ([TrackerStageCells.nameColour]).
  final Color? stageName;

  /// The colour of the title.
  final Color text;
  final ({String text, bool calling})? review;

  /// How much of the line the stages may take from a title that would fill
  /// the rest. A short title leaves them all it does not need.
  static const stagesShare = 0.6;

  /// The room between the title and the cells.
  static const gap = 8.0;

  @override
  Widget build(BuildContext context) {
    final task = keyed.task;
    final theme = Theme.of(context);
    final n = task.number;
    final style = this.style ?? heldTitleStyle(theme);
    final stages = task.stages;
    final named = heldNumbered(
      task,
      style: style,
      words: paint.words(theme.brightness),
      text: text,
      wraps: false,
      tipped: true,
      sign: sign,
    );
    if (stages == null) {
      return Align(alignment: Alignment.topLeft, child: named);
    }
    final said = switch (review) {
      final review? => (
        text: review.text,
        colour: review.calling ? theme.colorScheme.error : null,
      ),
      null => null,
    };
    return LayoutBuilder(
      builder: (context, constraints) => Row(
        // What a short title leaves stands between it and the stages.
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(child: named),
          const SizedBox(width: gap),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: _stagesRoom(
                context,
                constraints.maxWidth,
                style,
                stages.cycle.length,
              ),
            ),
            child: SelectionContainer.disabled(
              child: heldReadStages(
                stages,
                keyed.stages,
                (reasons) => TrackerStageCells.cut(
                  stages.cycle.length,
                  TrackerStageCells(
                    key: ValueKey('held-$n-cells'),
                    cycle: stages.cycle,
                    item: stages.item,
                    paint: paint,
                    plate: plate,
                    keyPrefix: 'held-$n-cell',
                    reasons: reasons,
                    calling: task.calling,
                    nameColour: stageName,
                    said: said,
                    tipped: true,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The most of a line [width] wide that a cycle of [stages] may take:
  /// what the title leaves free, or its share, or its cells, whichever is
  /// more, and never the room of the number.
  double _stagesRoom(
    BuildContext context,
    double width,
    TextStyle style,
    int stages,
  ) {
    final task = keyed.task;
    final number = cutLineWidth(
      context,
      TextSpan(text: task.ref),
      style: style.copyWith(fontWeight: _numberWeight),
    );
    final title = cutLineWidth(
      context,
      _namedMeasured(context, task),
      style: style,
    );
    final before = sign == null ? 0 : _signSize + _signGap;
    final beside = width - before - number - _numberGap - gap;
    return math.max(
      0,
      math.min(
        beside,
        math.max(
          math.max(width * stagesShare, beside - title),
          TrackerStageCells.cellsWidth(stages),
        ),
      ),
    );
  }
}

/// A task in a line: its number bold on its plate, its important fields after
/// it, cut with an ellipsis where they do not fit, «коротким плашкам нужны
/// important поля» (the owner, 2026-12-29, task 608), and right after them its
/// stage now, solid, flush with the plate at the top, the bottom and the
/// right, the corners the plate's: «в виде 3 у плашек задач между плашкой
/// этапа и плашкой самой задачи убери паддинг» (the owner, 2026-12-09
/// 20:50). A task with no stage now has its state there, a routine its run's
/// (task 613), as flush ([HeldTask.lineState]): «вид открытых задач (#263,
/// #264) сделай как работающие, т.е. без отступа между контуром и состоянием»
/// (the owner, 2026-12-11 13:32, task 261).
///
/// The plate is drawn [depth] sections in, on what is drawn in [on]: none
/// on the field's ground, in no line; an epic's section; a task's plate,
/// where «Ждёт» names the tasks it waits on a step deeper (task 261). Inside
/// one the line round it goes under the number, the stage and the state:
/// the stage, solid, covers its part of it. A line over them all round was
/// tried on the trial of task 261 and turned back: «контуры верни как было»
/// (the owner, 2026-12-11 16:11). Over it `#237 Title`, over its stage now
/// the card of the stage; a press opens it.
/// Its stages are read here too, though it shows no reason: the reading
/// stays for the views that do (`HeldTaskPlate`).
class HeldLinePlate extends StatelessWidget {
  const HeldLinePlate(this.keyed, {super.key, this.on, int? depth})
    : depth = depth ?? (on == null ? 0 : 1);

  final HeldKeyed keyed;

  /// The paint of what the plate stands on, none on the field's ground.
  final SectionPaint? on;

  /// How many sections the plate stands in: 1 on [on] unless said, 0 on
  /// the field's ground.
  final int depth;

  @override
  Widget build(BuildContext context) {
    final task = keyed.task;
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final paint = heldPlatePaint(context, task.block, on);
    final colour = paint.colour(brightness);
    final plate = heldPlateGround(theme, colour, depth);
    final corners = heldPlateCorners(depth);
    final stages = task.stages;
    final now = stages == null
        ? null
        : trackerStageNow(stages.cycle, stages.item);
    final inks = trackerStageInks(theme, paint, plate);
    final n = task.number;
    Widget read(Widget plate) => stages == null
        ? plate
        : heldReadStages(stages, keyed.stages, (_) => plate);
    final line = heldPlateLine(colour, depth);
    // The ground and the line under the number and the stage, as a section
    // lays them under what it holds: the stage, clipped to the corners,
    // covers its part of the line. No larger than a plate with no line: a
    // DecoratedBox, unlike a Container, leaves no room for its border.
    Widget framed(Widget held) => DecoratedBox(
      key: ValueKey('held-$n-line-plate'),
      decoration: BoxDecoration(
        color: plate,
        border: line?.border,
        borderRadius: corners,
      ),
      child: held,
    );
    // What the plate names of the task. Over the stage now opens its card
    // alone, not the two at once (the review of task 539, finding 4).
    Widget tipped(Widget child) =>
        LineTooltip(message: heldWhole(task), child: child);
    final ref = Text(
      task.ref,
      key: ValueKey('held-$n-number'),
      maxLines: 1,
      softWrap: false,
      overflow: task.routine ? TextOverflow.ellipsis : null,
      style: heldTitleStyle(
        theme,
      ).copyWith(color: paint.words(brightness), fontWeight: FontWeight.w700),
    );
    final fields = task.fields;
    final number = Container(
      padding: _numberPadding,
      child: Align(
        widthFactor: 1,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // A routine's key, up to 40 letters, gives way in a narrow
            // window: its state after it says more.
            if (task.routine) Flexible(child: ref) else ref,
            if (fields != null) ...[
              const SizedBox(width: _numberGap),
              Flexible(
                child: TrackerFieldLinks(
                  onAddress: task.onAddress,
                  builder: (linked) => Text.rich(
                    TextSpan(children: heldFields(fields, linked)),
                    key: ValueKey('held-$n-line-fields'),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: heldTitleStyle(theme)
                        .copyWith(color: paint.words(brightness)),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
    final named = now == null ? number : tipped(number);
    // Whether what stands before the stage or the state may be cut: the
    // fields, or a routine's key.
    final cuts = task.routine || fields != null;
    // The stage or the state beside the number: beside a number alone it is
    // what gives way, else on no more than [_besideRoom].
    Widget beside(double room, Widget child) => !cuts
        ? Flexible(child: child)
        : ConstrainedBox(
            constraints: BoxConstraints(maxWidth: room),
            child: child,
          );
    Widget drawn(double room) => ClipRRect(
      key: ValueKey('held-$n-line'),
      borderRadius: corners,
      child: IntrinsicHeight(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // What may be cut takes what the stage leaves.
            if (cuts) Flexible(child: named) else named,
            // A stage named longer than the line is cut with an
            // ellipsis, its number whole: «название этапа из
            // workflow любой длины» (risk 3 of the design of task
            // 237). As wide as its name, no wider.
            if (now != null)
              beside(
                room,
                // Under the reading, which holds the card's hover:
                // the stage opens its card, the number does not
                // (task 542).
                Builder(
                  builder: (context) => trackerStageWords(
                    context,
                    cut: false,
                    Container(
                      key: ValueKey('held-$n-line-stage'),
                      color: inks.fillNow(calling: task.calling),
                      padding: const EdgeInsets.fromLTRB(6, 2, 7, 2),
                      child: Align(
                        widthFactor: 1,
                        child: Text(
                          now.name,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: trackerPlateType(theme, trackerStageNowSize)
                              .copyWith(
                                color: inks.inkNow(calling: task.calling),
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ),
                    ),
                  ),
                ),
              )
            else if (task.state.isNotEmpty)
              beside(
                room,
                KeyedSubtree(
                  key: ValueKey('held-$n-line-state'),
                  child: task.lineState(colour),
                ),
              ),
          ],
        ),
      ),
    );
    final whole = SelectionContainer.disabled(
      child: heldOpening(
        task.open,
        read(
          framed(
            !cuts
                ? drawn(double.infinity)
                : LayoutBuilder(
                    builder: (context, constraints) => drawn(
                      _besideRoom(context, constraints.maxWidth, fields),
                    ),
                  ),
          ),
        ),
      ),
    );
    return now == null ? tipped(whole) : whole;
  }

  /// The most of a line [width] wide the stage or the state beside [fields] or
  /// a routine's key may take: what the number and the fields leave free, or
  /// half the line, whichever is more. The fields and the key take the rest,
  /// and are cut only where the two do not fit (the review of task 608,
  /// finding 1).
  double _besideRoom(
    BuildContext context,
    double width,
    List<TrackerFieldWords>? fields,
  ) {
    final style = heldTitleStyle(Theme.of(context));
    final number = cutLineWidth(
      context,
      TextSpan(text: keyed.task.ref),
      style: style.copyWith(fontWeight: _numberWeight),
    );
    final said = fields == null
        ? 0.0
        : _numberGap +
              cutLineWidth(
                context,
                TextSpan(
                  children: heldFields(
                    fields,
                    TrackerFieldLinks.measured(context, keyed.task.onAddress),
                  ),
                ),
                style: style,
              ).ceilToDouble();
    final named = _numberPadding.horizontal + number.ceilToDouble() + said;
    return math.max(width / 2, width - named);
  }

  static const _numberPadding = EdgeInsets.fromLTRB(6, 2, 5, 2);
}

/// A task closed: the sign of how, a tick for done in the palette's green,
/// a cross for dropped in its red, and its number, in a contour of the
/// Archive block's colour with no fill, the same in every view. Over it its
/// title; a press opens it (task 182). Its number in the quiet words of a
/// row on the ground it stands on, of a section or a plate in [tint] or of
/// none ([trackerQuiet]), as the Agents block writes them: «цвета текста нужно
/// везде поправить по тому же принципу, как в агентах» (the owner,
/// 2026-12-10 17:00). Keyed `session-words-closed-<project>#<number>`, or
/// [chipKey].
class HeldClosedChip extends StatelessWidget {
  const HeldClosedChip(this.task, {super.key, this.tint, this.chipKey});

  final ClosedTask task;

  /// The colour of what the chip stands on, none outside a section.
  final Color? tint;

  /// The key of the chip's press; by its project and number when none.
  final Key? chipKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final archive = blockPaint(context, CompactBlockKind.trackerArchive);
    final style = trackerStageStyle(theme);
    return Tooltip(
      message: task.title,
      child: SelectionContainer.disabled(
        child: heldOpening(
          task.open,
          Container(
            // By its project too: two projects' tasks may have one number.
            key:
                chipKey ??
                ValueKey('session-words-closed-${task.project}#${task.number}'),
            padding: const EdgeInsets.fromLTRB(4, 1.5, 6, 1.5),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(3),
              border: Border.all(
                color: tintedOutline(archive.colour(brightness)),
              ),
            ),
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: task.done ? trackerGlyph(TrackerStatus.done) : '✗',
                    style: style.copyWith(
                      color: sectionHueColour(
                        task.done ? SectionHue.green : SectionHue.red,
                        brightness,
                      ),
                    ),
                  ),
                  TextSpan(
                    text: ' #${task.number}',
                    style: style.copyWith(
                      // On a plate or a section, the plate's quiet colour
                      // ([trackerQuiet], task 265); the quiet words' grey
                      // on the window's field.
                      color: switch (tint) {
                        final tint? => trackerQuiet(theme, tint),
                        null =>
                          quietIn(
                                theme,
                                theme.textTheme.bodySmall,
                                null,
                              )?.color ??
                              theme.colorScheme.onSurfaceVariant,
                      },
                    ),
                  ),
                ],
              ),
              key: ValueKey(
                'session-words-closed-${task.project}#${task.number}-words',
              ),
              maxLines: 1,
              softWrap: false,
            ),
          ),
        ),
      ),
    );
  }
}
