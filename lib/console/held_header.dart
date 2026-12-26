import 'package:material_ui/material_ui.dart';

import '../app/action_log.dart';
import '../l10n/app_localizations.dart';
import '../panel/block_colour.dart' show blockPaint;
import '../panel/blocks/agent_marks.dart' show AgentSign;
import '../panel/compact_block.dart' show HoverGround;
import '../todo/todo_row_parts.dart' show todoMarkWidth;
import '../tracker/tracker_stage_pills.dart';
import 'held_plates.dart';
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
    final tasks = <HeldKeyed>[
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
        heldClosedRow(closedOver, key: const ValueKey('session-words-closed')),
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
              for (final task in closedOver) HeldClosedChip(task),
            for (final keyed in outside) HeldLinePlate(keyed),
          ],
        ),
      if (view != HeldView.line)
        for (final keyed in outside) HeldTaskPlate(keyed, view: view),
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

  final HeldKeyed section;
  final List<HeldKeyed> tasks;
  final List<ClosedTask> closed;
  final HeldView view;
  final Widget Function(Color colour)? button;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final section = this.section.task;
    final stagesKey = this.section.stages;
    final paint = blockPaint(context, section.block);
    final (:colour, :ground, :band, :words) = heldSectionColours(theme, paint);
    final title = trackerPlateType(theme, HeldHeader.bandTitleSize);
    final stages = section.stages;
    final n = section.number;
    final body = <Widget>[
      if (view == HeldView.full && stages != null)
        SelectionContainer.disabled(
          child: heldReadStages(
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
            for (final task in closed) HeldClosedChip(task, tint: colour),
            for (final keyed in tasks) HeldLinePlate(keyed, on: paint),
          ],
        ),
      if (view != HeldView.line) ...[
        if (closed.isNotEmpty)
          heldClosedRow(closed, key: ValueKey('held-$n-closed'), tint: colour),
        for (final keyed in tasks)
          HeldTaskPlate(keyed, view: view, epic: paint),
      ],
    ];
    final progress = section.progress;
    final pressed = button;
    // As high in every view, the stage now on it or not: the button on it
    // stays where it is. Its words in the middle of it.
    return HeldSection(
      sectionKey: ValueKey('held-$n-section'),
      bandKey: ValueKey('held-$n-band'),
      paint: paint,
      body: body,
      band: Row(
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) => Row(
                children: [
                  Flexible(
                    child: heldOpening(
                      section.open,
                      heldNumbered(
                        section,
                        style: title,
                        words: words,
                        text: words,
                        wraps: false,
                        sign: section.kind == HeldKind.epic
                            ? AgentSign.peak
                            : null,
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
                        child: heldReadStages(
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
                child: section.pill(colour),
              ),
            ),
          ],
          if (progress != null && progress.total > 0) ...[
            const SizedBox(width: 8),
            ...heldProgress(theme, n, progress, ground: ground, words: words),
          ],
          if (pressed != null) ...[const SizedBox(width: 8), pressed(words)],
        ],
      ),
    );
  }
}

/// The button of the views of the Conversation's header (task 237): its
/// sign draws the view it goes to — from the full one a list, from the
/// compact one a grid, from the line the lines — and the pointer over it
/// names it; a press goes there ([HeldView.next]). In [colour]: its epic's
/// words on its band, the quiet text with none. The hand over it, and the
/// ground the window's small buttons wear under the pointer
/// ([HoverGround]) while it takes a press: «под указателем подсвечена»
/// (the design of task 261), in the Conversation and on an epic's tab.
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
