import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../panel/block_arrangement.dart' show CompactBlockKind;
import '../panel/block_colour.dart' show blockPaint;
import '../panel/blocks/section_colours.dart';
import '../panel/compact_block.dart'
    show headingBand, loudIn, quietIn, tintedGround, tintedOutline;
import '../todo/todo_row_parts.dart' show todoMarkWidth;
import '../tracker/tracker_model.dart' show TrackerStatus;
import '../tracker/tracker_row_parts.dart' show TrackerTypeSign, trackerGlyph;
import '../tracker/tracker_stage_pills.dart';
import 'held_view.dart';
import 'session_words.dart';

/// The tracker's items a session holds, at the top of its Conversation
/// over the session's own lines, drawn as the panel draws them: «этапы —
/// плашками, как состояние на панели; кнопка, сворачивающая
/// и разворачивающая шапку» (the owner, 2026-12-09), then three views for
/// the two (task 237, the mock of its fifth and sixth rounds).
///
/// From the top: the tasks closed of no epic it names ([closedOver]); each
/// epic and release it holds, a section in its block's colour, as a
/// project of the Agents block — its band, its stages in the full view,
/// then its tasks closed ([closedUnder]), then its tasks at work, in the
/// order their tabs stand; then the tasks of no epic it names, a plate
/// each. The button over it all goes round the three views ([view],
/// [onView]): at the right end of the first section's band, or with none
/// in a column of its own right of the first line, which the rest leaves
/// empty, so that it stays where it is as the views turn. No item at work,
/// no button.
///
/// Each item's stages are read where they stand in every view, the line's
/// too, under a key of its own the views share ([_HeldHeaderState]): a
/// turn of the view moves the reading and does not read the task again
/// (finding 2 of the review of task 237).
class HeldHeader extends StatefulWidget {
  const HeldHeader({
    super.key,
    required this.tasks,
    this.closedOver = const [],
    this.closedUnder = const {},
    this.view = HeldView.full,
    this.onView,
  });

  /// The items held, in their tabs' order.
  final List<HeldTask> tasks;

  /// The tasks closed of no epic among [tasks], in the order they closed.
  final List<ClosedTask> closedOver;

  /// The tasks closed of each epic among [tasks], by the epic.
  final Map<({String project, int number}), List<ClosedTask>> closedUnder;

  final HeldView view;
  final ValueChanged<HeldView>? onView;

  /// The room between plates, rows and sections, both ways: «зазор по
  /// горизонтали и по вертикали один — 4 точки» (the owner, 2026-12-09).
  static const gap = trackerStageGap;

  /// The most of a plate's first line its state's pill takes: its title
  /// has the rest.
  static const stateShare = 0.4;

  /// The room round the header in the field, as the sixth mock the owner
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
  static const signCell = Size(todoMarkWidth, 16);
  static const signGap = 3.0;

  /// How far under the top of a plate's first line its state's pill
  /// stands, as the mock has it.
  static const stateTop = 2.0;

  @override
  State<HeldHeader> createState() => _HeldHeaderState();
}

/// An item held with the key its stages are read under.
typedef _Keyed = ({HeldTask task, GlobalKey stages});

class _HeldHeaderState extends State<HeldHeader> {
  /// The key of each item's stages, by what the item is
  /// ([_identities]): kept while the item is held.
  final _stageKeys = <String, GlobalKey>{};

  /// What each of [tasks] is, in their order: its kind, number and folder,
  /// and how many such stand before it, so that no two share one.
  static List<String> _identities(List<HeldTask> tasks) {
    final seen = <String, int>{};
    return [
      for (final task in tasks)
        () {
          final what =
              '${task.kind.name}#${task.number}#${task.stages?.item.folder}';
          final before = seen[what] ?? 0;
          seen[what] = before + 1;
          return '$what#$before';
        }(),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final view = widget.view;
    final onView = widget.onView;
    final closedOver = widget.closedOver;
    final closedUnder = widget.closedUnder;
    final identities = _identities(widget.tasks);
    _stageKeys.removeWhere((what, _) => !identities.contains(what));
    final tasks = <_Keyed>[
      for (final (index, task) in widget.tasks.indexed)
        (
          task: task,
          stages: _stageKeys.putIfAbsent(identities[index], GlobalKey.new),
        ),
    ];
    const gap = HeldHeader.gap;
    final sections = [
      for (final keyed in tasks)
        if (keyed.task.kind != HeldKind.task) keyed,
    ];
    final named = {
      for (final section in sections)
        if (section.task.kind == HeldKind.epic) ?section.task.epic,
    };
    bool inSection(HeldTask task) =>
        task.kind == HeldKind.task && named.contains(task.within);
    final outside = [
      for (final keyed in tasks)
        if (keyed.task.kind == HeldKind.task && !inSection(keyed.task)) keyed,
    ];
    final atWork = tasks.isNotEmpty;
    // In a line, the tasks closed and those at work share their line when
    // no section stands between them.
    final oneLine =
        view == HeldView.line && sections.isEmpty && outside.isNotEmpty;
    final rows = <Widget>[
      if (closedOver.isNotEmpty && !oneLine)
        _closedRow(closedOver, key: const ValueKey('session-words-closed')),
      for (final (index, section) in sections.indexed)
        _EpicSection(
          section: section,
          tasks: [
            for (final keyed in tasks)
              if (inSection(keyed.task) &&
                  keyed.task.within == section.task.epic)
                keyed,
          ],
          closed: switch (section.task.epic) {
            final epic? => closedUnder[epic] ?? const [],
            null => const [],
          },
          view: view,
          button: index == 0 && atWork
              ? (Color colour) => HeldViewButton(
                  key: const ValueKey('held-view-button'),
                  view: view,
                  colour: colour,
                  onView: onView,
                )
              : null,
        ),
      if (view == HeldView.line && outside.isNotEmpty)
        Wrap(
          key: const ValueKey('held-outside'),
          spacing: gap,
          runSpacing: gap,
          children: [
            if (oneLine)
              for (final task in closedOver) _ClosedChip(task),
            for (final keyed in outside) _LinePlate(keyed),
          ],
        ),
      if (view != HeldView.line)
        for (final keyed in outside) _TaskPlate(keyed, view: view),
    ];
    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (index, row) in rows.indexed) ...[
          if (index > 0) const SizedBox(height: gap),
          row,
        ],
      ],
    );
    if (sections.isNotEmpty || !atWork) {
      return SizedBox(width: double.infinity, child: column);
    }
    return SizedBox(
      width: double.infinity,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: column),
          const SizedBox(width: gap),
          HeldViewButton(
            key: const ValueKey('held-view-button'),
            view: view,
            colour: Theme.of(context).colorScheme.onSurfaceVariant,
            onView: onView,
          ),
        ],
      ),
    );
  }
}

/// The tasks closed of [closed], a chip each, wrapping, [HeldHeader.gap]
/// apart both ways; on the ground of a section in [tint], none outside one.
Widget _closedRow(List<ClosedTask> closed, {required Key key, Color? tint}) =>
    Wrap(
      key: key,
      spacing: HeldHeader.gap,
      runSpacing: HeldHeader.gap,
      children: [for (final task in closed) _ClosedChip(task, tint: tint)],
    );

/// What [stages] builds ([HeldStages.read]), under [key], which the item
/// keeps in every view: a turn of the view moves its reading, read once,
/// and does not read the task again.
Widget _readStages(
  HeldStages stages,
  GlobalKey key,
  Widget Function(Map<String, String> reasons) build,
) => KeyedSubtree(key: key, child: stages.read(build));

/// The type of a plate's number and title: the panel's face at the mock's
/// size ([HeldHeader.titleSize]).
TextStyle _titleStyle(ThemeData theme) =>
    trackerPlateType(theme, HeldHeader.titleSize);

/// [child], which a press opens [open] by, the hand over it.
Widget _opening(VoidCallback open, Widget child) => MouseRegion(
  cursor: SystemMouseCursors.click,
  child: GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: open,
    child: child,
  ),
);

/// An item's number, `#237`, bold (w700, as the mock) in its block's
/// words, with no part in the words chosen; and its title in the text's colour, chosen and copied
/// as words are.
Widget _numbered(
  HeldTask task, {
  required TextStyle style,
  required Color words,
  required Color text,
  bool wraps = true,
}) => Row(
  mainAxisSize: MainAxisSize.min,
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    SelectionContainer.disabled(
      child: Text(
        '#${task.number}',
        key: ValueKey('held-${task.number}-number'),
        maxLines: 1,
        softWrap: false,
        style: style.copyWith(color: words, fontWeight: FontWeight.w700),
      ),
    ),
    const SizedBox(width: 4),
    Flexible(
      child: Text(
        task.title,
        key: ValueKey('held-${task.number}'),
        maxLines: wraps ? null : 1,
        overflow: wraps ? null : TextOverflow.ellipsis,
        style: style.copyWith(color: text),
      ),
    ),
  ],
);

/// An epic or a release the session holds, as a project of the Agents block
/// stands: its ground in its block's colour, its band over it from edge to
/// edge, rounded as a section is. On the band its number and title, which
/// a press opens it by; in the compact view and the line its stage now
/// after them; its pill when it says more than that it is at work — an
/// epic waiting for the owner, one open with no lead, one closed — an
/// epic's progress, as its heading on the panel has it, and the button of
/// the views on the first. Under the band the stages in the full view, the
/// tasks it closed, then its tasks at work. The stage now on the band takes
/// no more than [HeldHeader.stateShare] of the room the title leaves free,
/// cut with an ellipsis past it; the title gives way first: «название
/// этапа из workflow любой длины» (risk 3 of the design of task 237).
class _EpicSection extends StatelessWidget {
  const _EpicSection({
    required this.section,
    required this.tasks,
    required this.closed,
    required this.view,
    this.button,
  });

  final _Keyed section;
  final List<_Keyed> tasks;
  final List<ClosedTask> closed;
  final HeldView view;
  final Widget Function(Color colour)? button;

  /// A section's corners, as the Agents block rounds its own.
  static const radius = 6.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final section = this.section.task;
    final stagesKey = this.section.stages;
    final paint = blockPaint(context, section.block);
    final colour = paint.colour(brightness);
    final ground = tintedGround(theme, colour);
    final band = headingBand(theme, colour);
    final words = paint.words(brightness);
    final title = trackerPlateType(theme, HeldHeader.bandTitleSize);
    final stages = section.stages;
    final n = section.number;
    final body = <Widget>[
      if (view == HeldView.full && stages != null)
        SelectionContainer.disabled(
          child: _readStages(
            stages,
            stagesKey,
            (reasons) => TrackerStagePills(
              key: ValueKey('held-$n-stages'),
              cycle: stages.cycle,
              item: stages.item,
              paint: paint,
              plate: ground,
              keyPrefix: 'held-$n-stage',
              reasons: reasons,
              calling: section.calling,
            ),
          ),
        ),
      if (view == HeldView.line && (closed.isNotEmpty || tasks.isNotEmpty))
        Wrap(
          key: ValueKey('held-$n-row'),
          spacing: HeldHeader.gap,
          runSpacing: HeldHeader.gap,
          children: [
            for (final task in closed) _ClosedChip(task, tint: colour),
            for (final keyed in tasks) _LinePlate(keyed, epic: paint),
          ],
        ),
      if (view != HeldView.line) ...[
        if (closed.isNotEmpty)
          _closedRow(closed, key: ValueKey('held-$n-closed'), tint: colour),
        for (final keyed in tasks) _TaskPlate(keyed, view: view, epic: paint),
      ],
    ];
    final progress = section.progress;
    final pressed = button;
    // As high in every view, the stage now on it or not: the button on it
    // stays where it is. Its words in the middle of it.
    final topBand = Container(
      key: ValueKey('held-$n-band'),
      height: HeldHeader.bandHeight,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: band,
        borderRadius: body.isEmpty
            ? BorderRadius.circular(radius)
            : const BorderRadius.vertical(top: Radius.circular(radius)),
      ),
      child: Row(
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) => Row(
                children: [
                  Flexible(
                    child: _opening(
                      section.open,
                      _numbered(
                        section,
                        style: title,
                        words: words,
                        text: words,
                        wraps: false,
                      ),
                    ),
                  ),
                  if (view != HeldView.full && stages != null) ...[
                    const SizedBox(width: 6),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: constraints.maxWidth * HeldHeader.stateShare,
                      ),
                      child: SelectionContainer.disabled(
                        child: _readStages(
                          stages,
                          stagesKey,
                          (_) => TrackerStageNow(
                            key: ValueKey('held-$n-now'),
                            cycle: stages.cycle,
                            item: stages.item,
                            paint: paint,
                            plate: band,
                            calling: section.calling,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (!section.plainWork) ...[
            const SizedBox(width: 8),
            SelectionContainer.disabled(
              child: Semantics(
                key: ValueKey('held-$n-state'),
                label: section.state,
                excludeSemantics: true,
                child: section.pill,
              ),
            ),
          ],
          if (progress != null && progress.total > 0) ...[
            const SizedBox(width: 8),
            // The mock's bar, four points thick and rounded, the part done
            // in the band's words on the section's ground.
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
          ],
          if (pressed != null) ...[const SizedBox(width: 8), pressed(words)],
        ],
      ),
    );
    return DecoratedBox(
      key: ValueKey('held-$n-section'),
      decoration: BoxDecoration(
        color: ground,
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          topBand,
          if (body.isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(HeldHeader.gap),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (index, row) in body.indexed) ...[
                    if (index > 0) const SizedBox(height: HeldHeader.gap),
                    row,
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// The paint of [task]'s plate, standing in the section of an epic in
/// [epic], none of no epic: its block's ([blockPaint]); in its epic, when
/// its block wears the epic's paint, that paint a step on, as the Agents
/// block paints a section inside another with no colour of its own
/// ([SectionPaint.nested], [paintSections]). A block of a colour of its
/// own, other than the epic's, keeps it, as a section the owner coloured
/// does (task 260).
SectionPaint _platePaint(
  BuildContext context,
  HeldTask task,
  SectionPaint? epic,
) {
  final own = blockPaint(context, task.block);
  return epic != null && own == epic ? epic.nested : own;
}

/// The corners of the plate of a task of no epic, in every view.
const _plateRadius = BorderRadius.all(Radius.circular(4));

/// The corners of a task's plate [depth] sections in: those of no epic its
/// own, in its epic a section's ([_EpicSection.radius]).
BorderRadius _plateCorners(int depth) => depth == 0
    ? _plateRadius
    : const BorderRadius.all(Radius.circular(_EpicSection.radius));

/// The ground of a task's plate in its block's colour [colour], [depth]
/// sections in — 0 of no epic, 1 in its epic — as the Agents block lays a
/// section that deep ([tintedGround]): «сделай фон задач как у вложенных
/// разделов в агентах» (the owner, 2026-12-10 16:59).
Color _plateGround(ThemeData theme, Color colour, int depth) =>
    tintedGround(theme, colour, depth: depth);

/// The line round a task's plate in its epic, as round a section inside
/// another on the Agents block: its colour [colour] at half
/// ([tintedOutline]), one point wide, a section's corners — «и цвет контура
/// тоже. и в целом сверь цвета. должно быть также у агентов» (the owner,
/// 2026-12-10 16:59). None of no epic.
BoxDecoration? _plateLine(Color colour, int depth) => depth == 0
    ? null
    : BoxDecoration(
        border: Border.all(color: tintedOutline(colour)),
        borderRadius: _plateCorners(depth),
      );

/// The colour of a task's title on its plate in its block's colour
/// [colour]: the name of a row on a section's ground in the Agents block
/// ([loudIn]) — «цвета текста нужно везде поправить по тому же принципу,
/// как в агентах» (the owner, 2026-12-10 17:00).
Color? _titleColour(ThemeData theme, Color colour) =>
    loudIn(theme, theme.textTheme.bodySmall, colour)?.color;

/// A task the session holds, in the full view or the compact one, on a
/// plate as the Agents block draws a section [depth] in: of no epic on its
/// block's colour as one at the top; in its epic in the epic's colour a
/// step on ([_platePaint]), its ground a step stronger, a line round it, as
/// a section inside another (task 260). On
/// it the sign of its kind, which a press turns; its number and title,
/// which a press opens it by; its state's pill on the right, on no more
/// than [HeldHeader.stateShare] of the line, in the compact view only when
/// it says more than that it is at work. Under them its stages as pills in
/// the full view; in the compact one its stages as cells after the title,
/// under it when they do not fit. The stages take their colours from the
/// plate.
class _TaskPlate extends StatelessWidget {
  const _TaskPlate(this.keyed, {required this.view, this.epic});

  final _Keyed keyed;
  final HeldView view;

  /// The paint of the epic's section the plate stands in, none of no epic.
  final SectionPaint? epic;

  /// How many sections the plate stands in: 1 in its epic, 0 of none.
  int get depth => epic == null ? 0 : 1;

  @override
  Widget build(BuildContext context) {
    final task = keyed.task;
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final paint = _platePaint(context, task, epic);
    final colour = paint.colour(brightness);
    final plate = _plateGround(theme, colour, depth);
    final title = _titleStyle(theme);
    final n = task.number;
    final stages = task.stages;
    final turnType = task.turnType;
    final named = _opening(
      task.open,
      _numbered(
        task,
        style: title,
        words: paint.words(brightness),
        text: _titleColour(theme, colour) ?? theme.colorScheme.onSurface,
      ),
    );
    final first = LayoutBuilder(
      builder: (context, constraints) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SelectionContainer.disabled(
            child: SizedBox.fromSize(
              key: ValueKey('held-$n-sign'),
              size: HeldHeader.signCell,
              child: TrackerTypeSign(
                type: task.type,
                keyPrefix: 'held-$n-type',
                onChange: turnType == null ? null : (_) => turnType(),
                cell: HeldHeader.signCell,
              ),
            ),
          ),
          const SizedBox(width: HeldHeader.signGap),
          Expanded(
            child: view == HeldView.compact && stages != null
                ? Wrap(
                    spacing: 8,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      named,
                      SelectionContainer.disabled(
                        child: _readStages(
                          stages,
                          keyed.stages,
                          (reasons) => TrackerStageCells(
                            key: ValueKey('held-$n-cells'),
                            cycle: stages.cycle,
                            item: stages.item,
                            paint: paint,
                            plate: plate,
                            keyPrefix: 'held-$n-cell',
                            reasons: reasons,
                            calling: task.calling,
                          ),
                        ),
                      ),
                    ],
                  )
                : Align(alignment: Alignment.topLeft, child: named),
          ),
          // Two points under the top of the line, as the mock stands it.
          if (view == HeldView.full || !task.plainWork)
            Padding(
              padding: const EdgeInsets.only(left: 6, top: HeldHeader.stateTop),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: constraints.maxWidth * HeldHeader.stateShare,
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
                      child: task.pill,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    return Container(
      key: ValueKey('held-$n-plate'),
      padding: HeldHeader.platePadding(view),
      decoration: BoxDecoration(
        color: plate,
        borderRadius: _plateCorners(depth),
      ),
      // Over the plate, not round it: a line in [Container.decoration]
      // would add its width to the room the plate leaves.
      foregroundDecoration: _plateLine(colour, depth),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          first,
          if (view == HeldView.full && stages != null) ...[
            const SizedBox(height: HeldHeader.gap),
            SelectionContainer.disabled(
              child: _readStages(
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
  }
}

/// A task the session holds in the line: its number bold on its plate, and
/// right after it its stage now, solid, flush with the plate at the top,
/// the bottom and the right, the corners the plate's: «в виде 3 у плашек
/// задач между плашкой этапа и плашкой самой задачи убери паддинг» (the
/// owner, 2026-12-09 20:50). The plate is drawn as [_TaskPlate]'s, [depth]
/// sections in: in its epic the line round it goes round the number and
/// under the stage, which stays solid (task 260). Over it `#237 Title ·
/// Stage`; a press opens it. Its stages are read here too, though it shows
/// no reason: the reading stays for the views that do ([HeldHeader]).
class _LinePlate extends StatelessWidget {
  const _LinePlate(this.keyed, {this.epic});

  final _Keyed keyed;

  /// The paint of the epic's section the plate stands in, none of no epic.
  final SectionPaint? epic;

  /// How many sections the plate stands in: 1 in its epic, 0 of none.
  int get depth => epic == null ? 0 : 1;

  @override
  Widget build(BuildContext context) {
    final task = keyed.task;
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final paint = _platePaint(context, task, epic);
    final colour = paint.colour(brightness);
    final plate = _plateGround(theme, colour, depth);
    final corners = _plateCorners(depth);
    final stages = task.stages;
    final now = stages == null
        ? null
        : trackerStageNow(stages.cycle, stages.item);
    final inks = trackerStageInks(theme, paint, plate);
    final n = task.number;
    Widget read(Widget plate) => stages == null
        ? plate
        : _readStages(stages, keyed.stages, (_) => plate);
    // The ground and the line under the number and the stage, as a section
    // lays them under what it holds: the stage, clipped to the corners,
    // covers its part of the line. No larger than a plate with no line.
    Widget framed(Widget line) => DecoratedBox(
      key: ValueKey('held-$n-line-plate'),
      decoration: BoxDecoration(
        color: plate,
        border: _plateLine(colour, depth)?.border,
        borderRadius: corners,
      ),
      child: line,
    );
    return Tooltip(
      message: now == null
          ? '#$n ${task.title}'
          : '#$n ${task.title} · ${now.name}',
      waitDuration: const Duration(milliseconds: 400),
      child: SelectionContainer.disabled(
        child: _opening(
          task.open,
          read(
            framed(
              ClipRRect(
                key: ValueKey('held-$n-line'),
                borderRadius: corners,
                child: IntrinsicHeight(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.fromLTRB(6, 2, 5, 2),
                        alignment: Alignment.center,
                        child: Text(
                          '#$n',
                          key: ValueKey('held-$n-number'),
                          maxLines: 1,
                          softWrap: false,
                          style: _titleStyle(theme).copyWith(
                            color: paint.words(brightness),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      // A stage named longer than the line is cut with an
                      // ellipsis, its number whole: «название этапа из
                      // workflow любой длины» (risk 3 of the design of task
                      // 237). As wide as its name, no wider.
                      if (now != null)
                        Flexible(
                          child: Container(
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
                                style:
                                    trackerPlateType(
                                      theme,
                                      trackerStageNowSize,
                                    ).copyWith(
                                      color: inks.inkNow(calling: task.calling),
                                      fontWeight: FontWeight.w600,
                                    ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A task the session closed: the sign of how, a tick for done in the
/// palette's green, a cross for dropped in its red, and its number, in a
/// contour of the Archive block's colour with no fill, the same in every
/// view. Over it its title; a press opens it (task 182). Its number in the
/// quiet words of a row on the ground it stands on, of a section in [tint]
/// or of none ([quietIn]), as the Agents block writes them: «цвета текста
/// нужно везде поправить по тому же принципу, как в агентах» (the owner,
/// 2026-12-10 17:00).
class _ClosedChip extends StatelessWidget {
  const _ClosedChip(this.task, {this.tint});

  final ClosedTask task;

  /// The colour of the section the chip stands in, none outside one.
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final archive = blockPaint(context, CompactBlockKind.trackerArchive);
    final style = trackerStageStyle(theme);
    return Tooltip(
      message: task.title,
      waitDuration: const Duration(milliseconds: 400),
      child: SelectionContainer.disabled(
        child: _opening(
          task.open,
          Container(
            // By its project too: two projects' tasks may have one number.
            key: ValueKey(
              'session-words-closed-${task.project}#${task.number}',
            ),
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
                      color:
                          quietIn(
                            theme,
                            theme.textTheme.bodySmall,
                            tint,
                          )?.color ??
                          theme.colorScheme.onSurfaceVariant,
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

/// The button of the views of the Conversation's header (task 237): its
/// sign draws the view it goes to — from the full one a list, from the
/// compact one a grid, from the line the lines — and the pointer over it
/// names it; a press goes there ([HeldView.next]). In [colour]: its epic's
/// words on its band, the quiet text with none. The hand over it.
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
    HeldView.compact => Icons.apps,
    HeldView.line => Icons.menu,
  };

  /// What the pointer over the button says in [view]: the view it goes to.
  static String tipOf(AppLocalizations words, HeldView view) =>
      switch (view.next) {
        HeldView.full => words.heldViewFull,
        HeldView.compact => words.heldViewCompact,
        HeldView.line => words.heldViewLine,
      };

  @override
  Widget build(BuildContext context) {
    final tip = tipOf(AppLocalizations.of(context)!, view);
    final pressed = onView;
    final VoidCallback? press = pressed == null
        ? null
        : () => pressed(view.next);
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
              child: SizedBox.square(
                dimension: todoMarkWidth,
                child: Icon(signOf(view), size: 15, color: colour),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
