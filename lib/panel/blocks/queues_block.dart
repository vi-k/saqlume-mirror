import 'dart:async';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show listEquals, mapEquals;
import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../app/app_controller.dart' show QueueProblem;
import '../../app/formatting.dart';
import '../../app/load_desk_presses.dart';
import '../../core/model/agent_session.dart';
import '../../core/model/load_desk.dart';
import '../../core/model/project_queue.dart';
import '../../core/model/settings.dart' show defaultConsentArmDelay;
import '../../l10n/app_localizations.dart';
import '../../shared/row_parts.dart' show BlockNote;
import '../../shared/window_measure.dart';
import '../../window/kept_queues.dart';
import '../../window/panel_tab.dart' show SidePanel;
import '../../window/shown_project.dart';
import '../../window/window_controller.dart';
import '../compact_block.dart';
import '../hover_card.dart';
import 'agent_marks.dart';
import 'agents_block.dart' show panelLabel;
import 'ask_buttons.dart';
import 'load_desk_rows.dart';
import 'section_colours.dart';
import 'section_palette.dart';
import 'session_sections.dart' show sessionNameColour;

/// How many commands wait for a place in the queues of [project]: the number
/// on the button of the Queues tab.
int commandsWaitingIn(List<ProjectQueue>? queues, String? project) => [
  for (final queue in queues ?? const <ProjectQueue>[])
    if (queue.project == project) queue.desk.waiting.length,
].fold(0, (sum, count) => sum + count);

/// The queues of the project whose console the centre shows (task 544): what
/// sessions ask to be done with them, for the owner's press, and each queue
/// with the commands that hold its places and wait for one, as the block of
/// the heavy runs draws them ([LoadDeskRows]).
///
/// A plain heading over a section for each queue, as the agents have for their
/// folders (task 598): he folds one, colours it and carries it among the
/// others, and the window keeps that ([KeptQueues]).
class QueuesBlock extends StatefulWidget {
  const QueuesBlock({
    super.key,
    required this.shown,
    required this.window,
    required this.panel,
    required this.queues,
    this.proposals = const [],
    this.problems = const {},
    this.presses,
    this.beat = 0,
    this.sessionOf,
    this.link,
    this.home = '',
    this.answered,
    this.leaving,
    this.onAnswer,
    this.onStop,
    this.onRemove,
    this.onDismissProblem,
    this.armDelay = defaultConsentArmDelay,
    this.onHover,
    this.cardFor,
    this.onCardChanged,
    this.onCloseCard,
    this.sectionSides = EdgeInsets.zero,
    this.onShowAll,
    this.onAskOutside,
  });

  /// Says whose project the centre shows ([ShownProject.queueProject]).
  final ShownProject shown;

  /// Keeps the order of the queues, their colours and folds.
  final WindowController window;

  /// Where the block stands, the left side for null: each panel has folds of
  /// its own.
  final SidePanel? panel;

  /// Every project's queues, the owner's presses laid over them; null from a
  /// helper that shows none.
  final List<ProjectQueue>? queues;
  final List<QueueProposal> proposals;

  /// What a removal or an answer could not do, by the queue's id or the
  /// proposal's.
  final Map<String, QueueProblem> problems;

  /// The owner's presses on a queue's desk; null leaves its buttons out.
  final LoadDeskPresses Function(ProjectQueue queue)? presses;

  /// See [LoadDeskBlock.beat].
  final int beat;
  final AgentSession? Function(String id)? sessionOf;
  final SessionRowLink? link;
  final String home;

  /// Whether the owner's answer to the proposal of an id is on its way.
  final bool Function(String id)? answered;

  /// Whether the queue of an id is being removed.
  final bool Function(String id)? leaving;
  final void Function(QueueProposal proposal, {required bool allow})? onAnswer;

  /// Stops a command of the queue, or kills one stopping already: a question
  /// goes before it, and so before [onRemove].
  final void Function(ProjectQueue queue, LoadRun run, {required bool kill})?
  onStop;
  final void Function(ProjectQueue queue)? onRemove;
  final void Function(String id)? onDismissProblem;

  /// How long «Allow» and «Decline» take no press after they came or moved.
  final Duration armDelay;

  /// The panel's card beside a row, as [LoadDeskBlock.onHover].
  final void Function(
    String? key,
    Rect row,
    WidgetBuilder? card,
    RowCardActions? actions,
  )?
  onHover;
  final String? cardFor;
  final VoidCallback? onCardChanged;
  final VoidCallback? onCloseCard;

  /// See [CompactBlock.sectionSides].
  final EdgeInsets sectionSides;

  /// Given while another block of the tab stands over its whole height: every
  /// queue is drawn by its heading alone, whatever he folded, and a press on
  /// one calls this and opens it.
  final VoidCallback? onShowAll;

  /// Asks the session in the centre to show a queue of another program: the
  /// last row, given while none is shown (task 610). Without a session to
  /// take the request the row says so instead of taking a press.
  final VoidCallback? onAskOutside;

  /// Whether [key] is the key of a queue's card or of a row in one.
  static bool ownsKey(String? key) => key?.startsWith(queueKeyPrefix) ?? false;

  bool get cardOpen => ownsKey(cardFor);

  @override
  State<QueuesBlock> createState() => _QueuesBlockState();
}

class _QueuesBlockState extends State<QueuesBlock> {
  /// The rows of each queue drawn, by its id.
  final Map<String, LoadDeskRows> _desks = {};

  /// The keys drawn last: the open card closes once its row is not among
  /// them, as [LoadDeskBlock.onCloseCard] says.
  Set<String> _drawn = const {};
  bool _cardLookPending = false;

  /// The queue, by the key of its card, whose set of colours is open there;
  /// closed on a pick, on a second press of the circle and with the card.
  String? _pickerFor;

  @override
  void didUpdateWidget(QueuesBlock old) {
    super.didUpdateWidget(old);
    if (widget.cardOpen &&
        (old.beat != widget.beat ||
            !listEquals(old.queues, widget.queues) ||
            !mapEquals(old.problems, widget.problems))) {
      widget.onCardChanged?.call();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.shown, widget.window]),
    builder: (context, _) {
      final words = AppLocalizations.of(context)!;
      final project = widget.shown.queueProject;
      final kept = widget.window.layout.keptQueues.at(project);
      final shown = queuesInOrder(widget.queues, project, kept: kept.order);
      if (_pickerFor != widget.cardFor) _pickerFor = null;
      final hint = _outsideHint(context, words);
      _follow(
        shown,
        kept,
        Theme.of(context).brightness,
        hint: hint?.onHover != null,
      );
      final asked = [
        for (final proposal in widget.proposals)
          if (proposal.project == project) proposal,
      ];
      // A sentence stands with its queue or proposal, and once that is gone
      // at the top.
      final homes = {
        for (final queue in shown) queue.id,
        for (final proposal in asked) proposal.id,
      };
      final lost = {
        for (final MapEntry(:key, :value) in widget.problems.entries)
          if (value.project == project && !homes.contains(key)) key: value.said,
      };
      // What can stand over a proposal's buttons: they move when it changes.
      final over = [
        for (final MapEntry(:key, :value) in lost.entries) '$key $value',
        for (final each in asked)
          '${each.id} ${widget.problems[each.id]?.said}',
      ].join('\n');
      final above = [
        for (final MapEntry(:key, :value) in lost.entries)
          _problem(context, key, value),
        for (final proposal in asked)
          _proposal(context, words, proposal, over: over),
      ];
      // The tab is not about the console's project: it says whose these are.
      final title = project == null
          ? words.blockQueues
          : words.queuesOf(project.split('/').last);
      final note = project == null
          ? words.blockNoConsole
          : widget.queues == null
          ? words.queuesOldHelper
          : above.isEmpty && shown.isEmpty
          ? words.queuesNone
          : null;
      if (note != null) {
        return hint == null
            ? CompactBlock.body(title: title, body: BlockNote(note))
            : CompactBlock(
                title: title,
                empty: '',
                rows: [
                  CompactRow(
                    label: note,
                    small: true,
                    wraps: true,
                    inked: false,
                  ),
                  hint,
                ],
              );
      }
      return LayoutBuilder(
        builder: (context, box) => CompactBlock(
          title: title,
          empty: '',
          sectionReach: agentsSectionReach,
          sectionSides: widget.sectionSides,
          rows: [
            ...above,
            for (final queue in shown)
              _queue(
                context,
                words,
                queue,
                among: shown,
                kept: kept,
                room: sectionHeadingRoom(
                  box.maxWidth,
                  widget.sectionSides,
                  WindowMeasure.of(context),
                ),
              ),
            ?hint,
          ],
        ),
      );
    },
  );

  /// The way to a queue of another program, for one who has never seen their
  /// block: it stands only once there is one (task 610). Not under a tall
  /// block, which leaves the queues their headings alone.
  CompactRow? _outsideHint(BuildContext context, AppLocalizations words) {
    final ask = widget.onAskOutside;
    if (ask == null || widget.onShowAll != null || widget.queues == null) {
      return null;
    }
    final ready = widget.shown.send != null;
    final colour = Theme.of(context).colorScheme.onSurfaceVariant;
    return CompactRow(
      key: const ValueKey('queues-outside-hint'),
      mark: AgentMark(AgentSign.plus, size: 10, color: colour),
      label: ready ? words.outsideHint : words.outsideHintNoSession,
      small: true,
      dimmed: true,
      wraps: true,
      startsGroup: true,
      lit: widget.cardFor == _outsideHintKey,
      onTap: ready
          ? acted(const Act(OwnerAction.loadPress, what: ActOf.queueShow), ask)
          : null,
      onHover: ready ? _hoverHint : null,
    );
  }

  static const _outsideHintKey = '${queueKeyPrefix}outside-hint';

  void _hoverHint(bool inside, Rect row) => widget.onHover?.call(
    inside ? _outsideHintKey : null,
    row,
    inside ? (_) => const OutsideHintCard() : null,
    null,
  );

  /// Hands every queue of [shown] its newest desk, and looks whether the row
  /// of the open card is still there.
  void _follow(
    List<ProjectQueue> shown,
    ProjectQueues kept,
    Brightness ground, {
    required bool hint,
  }) {
    final ids = {for (final queue in shown) queue.id};
    _desks.removeWhere((id, _) => !ids.contains(id));
    for (final queue in shown) {
      final presses = widget.presses?.call(queue);
      final stop = widget.onStop;
      final view = LoadDeskView(
        desk: queue.desk,
        queue: queue.id,
        ofBranch: queue.branch != null,
        tint: _paintOf(queue, kept).colour(ground),
        problems: presses?.problems ?? const {},
        underWay: presses?.underWay,
        sessionOf: widget.sessionOf,
        link: widget.link,
        home: widget.home,
        onHold: presses == null
            ? null
            : (held) => unawaited(presses.setHold(held)),
        onStop: presses == null || stop == null
            ? null
            : (run, {required kill}) => stop(queue, run, kill: kill),
        onMove: presses == null
            ? null
            : (token, {required up}) => unawaited(presses.move(token, up: up)),
        onDismissProblem: presses?.dismissProblem,
        onHover: widget.onHover,
        cardFor: widget.cardFor,
      );
      switch (_desks[queue.id]) {
        case final rows?:
          rows.view = view;
        case null:
          _desks[queue.id] = LoadDeskRows(view);
      }
    }
    _drawn = {
      if (hint) _outsideHintKey,
      for (final queue in shown) ...[
        _cardKey(queue.id),
        if (!_foldedOf(queue)) ..._desks[queue.id]!.keys,
      ],
    };
    if (widget.cardOpen && !_drawn.contains(widget.cardFor)) _lookAtCard();
  }

  void _lookAtCard() {
    if (_cardLookPending) return;
    _cardLookPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _cardLookPending = false;
      if (!mounted) return;
      if (widget.cardOpen && !_drawn.contains(widget.cardFor)) {
        widget.onCloseCard?.call();
      }
    });
  }

  static String _cardKey(String id) => '$queueKeyPrefix$id';

  static SectionPaint _paintOf(ProjectQueue queue, ProjectQueues kept) =>
      switch (kept.colours[queue.name]) {
        final hue? => SectionPaint(hue: hue, step: 0, byOwner: true),
        null => defaultSectionPaint,
      };

  bool _foldedOf(ProjectQueue queue) =>
      widget.onShowAll != null ||
      widget.window.layout
          .queuesFoldedOn(queue.project, widget.panel)
          .contains(queue.name);

  CompactRow _problem(BuildContext context, String id, String said) =>
      CompactRow(
        key: ValueKey('queue-problem-$id'),
        label: said,
        failure: true,
        wraps: true,
        trailing: switch (widget.onDismissProblem) {
          final dismiss? => RowAction.sign(
            key: Key('queue-problem-dismiss-$id'),
            sign: AgentMark(
              AgentSign.cross,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            tooltip: AppLocalizations.of(context)!.rowActionDismiss,
            act: const Act(OwnerAction.loadPress, what: ActOf.dismiss),
            onPressed: () => dismiss(id),
          ),
          null => null,
        },
      );

  // --- What sessions ask ----------------------------------------------------

  CompactSection _proposal(
    BuildContext context,
    AppLocalizations words,
    QueueProposal proposal, {
    required String over,
  }) {
    final theme = Theme.of(context);
    final row = switch (proposal.session) {
      final id? => widget.sessionOf?.call(id),
      null => null,
    };
    final link = widget.link;
    final answer = widget.onAnswer;
    final answered = widget.answered?.call(proposal.id) ?? false;
    final problem = widget.problems[proposal.id];
    // One to be removed says what it is.
    final places = proposal.places ?? proposal.placesWas;
    final purpose = proposal.purpose ?? proposal.purposeWas ?? '';
    final was = proposal.placesWas;
    final purposeWas = proposal.purposeWas;
    // One to be removed says how they go now.
    final landing = proposal.landing ?? proposal.landingWas;
    final landingWas = proposal.landingWas;
    return CompactSection(
      id: 'queue-ask-${proposal.id}',
      label: proposal.ofLandings
          ? words.landingAskTitle(proposal.kind.name)
          : words.queueAskTitle(proposal.kind.name, proposal.name),
      folds: false,
      tint: askTint,
      byOwner: true,
      wraps: true,
      // On the light band the tint itself is too pale for words.
      colour: theme.brightness == Brightness.light ? askWords : null,
      entries: [
        CompactRow(
          key: ValueKey('queue-ask-what-${proposal.id}'),
          lead: switch (row) {
            final row? => panelLabel(row),
            null when proposal.fromFile => words.queueAskFile,
            null when proposal.foreign => words.queueForeignSession,
            null => proposal.sessionName ?? words.queueAskUnknown,
          },
          leadIsSession: !proposal.fromFile,
          leadColour: sessionNameColour(context, proposal.session),
          label: landing != null
              ? words.landingAskInto(landing.into, landing.by.name)
              : places == null
              ? purpose
              : was != null && was != places
              ? words.queueAskPlaces(was, places, purpose)
              : words.queueAskWhat(places, purpose),
          small: true,
          wraps: true,
          onTap: row == null || link == null
              ? null
              : acted(
                  Act(OwnerAction.sessionOpen, session: row),
                  () => link.open(row.id),
                ),
        ),
        if (landing != null) ...[
          CompactRow(
            key: ValueKey('queue-ask-check-${proposal.id}'),
            label: _checkWords(words, landing),
            small: true,
            wraps: true,
          ),
          if (proposal.kind == QueueProposalKind.make)
            CompactRow(
              key: ValueKey('queue-ask-branches-${proposal.id}'),
              label: words.landingAskBranches,
              small: true,
              wraps: true,
            ),
          if (landingWas != null && landingWas != landing)
            CompactRow(
              key: ValueKey('queue-ask-was-${proposal.id}'),
              label: switch (landingWas.check) {
                final check? => words.landingAskWas(
                  landingWas.into,
                  landingWas.by.name,
                  check,
                ),
                null => words.landingAskWasUnchecked(
                  landingWas.into,
                  landingWas.by.name,
                ),
              },
              small: true,
              dimmed: true,
              wraps: true,
            ),
        ],
        if (purposeWas != null && purposeWas != purpose)
          CompactRow(
            key: ValueKey('queue-ask-was-${proposal.id}'),
            label: words.queueAskWas(purposeWas),
            small: true,
            dimmed: true,
            wraps: true,
          ),
        if (problem != null) _problem(context, proposal.id, problem.said),
        CompactRow(
          key: ValueKey('queue-ask-buttons-${proposal.id}'),
          label: '',
          actionFills: true,
          trailingAction: AskButtons(
            id: proposal.id,
            over: over,
            armDelay: widget.armDelay,
            onAnswer: answer == null || answered
                ? null
                : (allow) => answer(proposal, allow: allow),
          ),
        ),
      ],
    );
  }

  // --- A queue --------------------------------------------------------------

  /// [room] is what its heading has for the name and [_actionsOf].
  CompactSection _queue(
    BuildContext context,
    AppLocalizations words,
    ProjectQueue queue, {
    required List<ProjectQueue> among,
    required ProjectQueues kept,
    required double room,
  }) {
    final rows = _desks[queue.id]!;
    final ground = Theme.of(context).brightness;
    final hover = widget.onHover;
    final key = _cardKey(queue.id);
    final said = widget.problems[queue.id];
    final paint = _paintOf(queue, kept);
    final tint = paint.colour(ground);
    final folded = _foldedOf(queue);
    return CompactSection(
      id: key,
      label: queue.title,
      mark: AgentMark(
        queue.branch == null ? AgentSign.queue : AgentSign.branch,
        size: 12,
        color: paint.words(ground),
      ),
      tint: tint,
      colour: paint.words(ground),
      byOwner: paint.byOwner,
      folded: folded,
      onTap: acted(
        Act(OwnerAction.blockFold, what: ActOf.section, on: !folded),
        () {
          widget.onShowAll?.call();
          widget.window.setQueueFolded(
            queue.project,
            queue.name,
            panel: widget.panel,
            folded: !folded,
          );
        },
      ),
      carry: _carry(queue, among, kept),
      onHover: hover == null
          ? null
          : (inside, rect) => hover(
              inside ? key : null,
              rect,
              inside ? (context) => _card(context, queue.id) : null,
              inside ? _actions(queue.id) : null,
            ),
      actions: _actionsOf(context, words, queue, rows, room),
      entries: folded
          // What a press on the heading or on its card could not do, which
          // both take while the rows are folded away.
          ? [
              if (said != null) _problem(context, queue.id, said.said),
              ?rows.holdProblem(context),
            ]
          : [
              CompactRow(
                key: ValueKey('$key/purpose'),
                label: _purpose(words, queue),
                small: true,
                dimmed: true,
                wraps: true,
                tint: tint,
              ),
              if (said != null) _problem(context, queue.id, said.said),
              ...rows.entries(context),
            ],
    );
  }

  /// The least of a name that still tells one queue from another.
  static const double _leastName = 48;

  /// What stands after the name of [queue] on its heading. In a narrow panel
  /// «held» gives way to its sign, then the count of the waiting goes, and the
  /// words «free» after it, and at last the count itself, so that
  /// [_leastName] of the name is left of [room]; the card says all of it, and
  /// the name is the last to be cut.
  List<Widget> _actionsOf(
    BuildContext context,
    AppLocalizations words,
    ProjectQueue queue,
    LoadDeskRows rows,
    double room,
  ) {
    final theme = Theme.of(context);
    final desk = queue.desk;
    // On the band of a heading the quiet words of a row are too pale.
    final small = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    double wide(String text, TextStyle? style) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: DefaultTextStyle.of(context).style.merge(style),
        ),
        textDirection: TextDirection.ltr,
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    final measure = WindowMeasure.of(context);
    final hold = rows.holdButton(context);
    final taken = words.loadDeskTaken(desk.taken, desk.places);
    final counted = desk.waiting.isNotEmpty
        ? taken + words.loadDeskWaiting(desk.waiting.length)
        : desk.taken == 0 && !desk.held
        ? words.loadDeskFree(desk.free, desk.places)
        : taken;
    final left =
        room -
        math.min(_leastName, wide(queue.title, theme.textTheme.bodySmall)) -
        _signGap -
        (hold == null ? 0 : measure(BlockAction.size.width));
    // From all that is to be said down to nothing: the first there is room for.
    final ways = <({bool short, String? count})>[
      (short: false, count: counted),
      if (desk.held) (short: true, count: counted),
      if (counted != taken) (short: true, count: taken),
      (short: true, count: null),
    ];
    double widthOf(({bool short, String? count}) way) {
      final held = switch (way.short) {
        _ when !desk.held => 0,
        true => measure(LoadDeskRows.heldSignSide) + _heldGap,
        false => wide(words.loadDeskHeld, small) + _heldGap,
      };
      final count = way.count;
      return held + (count == null ? 0 : wide(count, small));
    }

    final way = ways.firstWhere(
      (way) => widthOf(way) <= left,
      orElse: () => ways.last,
    );
    return [
      if (rows.heldSign(context, short: way.short) case final held?) ...[
        held,
        const SizedBox(width: _heldGap),
      ],
      if (way.count case final count?) Text(count, maxLines: 1, style: small),
      const SizedBox(width: _signGap),
      ?hold,
    ];
  }

  static const double _heldGap = 5;
  static const double _signGap = 3;

  /// Carries [queue] by its heading among those of its project, [among] in
  /// the order they stand; nothing for one with no other to pass.
  SectionCarry? _carry(
    ProjectQueue queue,
    List<ProjectQueue> among,
    ProjectQueues kept,
  ) {
    if (among.length < 2) return null;
    final names = {for (final each in among) _cardKey(each.id): each.name};
    List<String>? moved(String moved, {required bool before}) =>
        switch (names[moved]) {
          final name? => queueOrderMoved(
            kept: kept.order,
            shown: [...names.values],
            moved: name,
            beside: queue.name,
            before: before,
          ),
          null => null,
        };
    return SectionCarry(
      among: 'queues:${queue.project}',
      fits: (id, {required before}) => moved(id, before: before) != null,
      onDrop: (id, {required before}) {
        if (moved(id, before: before) case final order?) {
          act(
            const Act(
              OwnerAction.sectionChange,
              by: ActBy.drag,
              what: ActOf.move,
            ),
          );
          widget.window.setQueueOrder(queue.project, order);
        }
      },
    );
  }

  /// What a queue is for: a branch's says it in the window's words.
  static String _purpose(AppLocalizations words, ProjectQueue queue) =>
      switch (queue.landing) {
        LandingRule(:final by, :final check?) => words.landingHow(
          by.name,
          check,
        ),
        LandingRule(:final by) => words.landingHowUnchecked(by.name),
        null when queue.branch != null => words.landingBranch,
        null => queue.purpose,
      };

  ProjectQueue? _queueOf(String id) =>
      widget.queues?.where((queue) => queue.id == id).firstOrNull;

  SectionPaint _paintNow(ProjectQueue queue) =>
      _paintOf(queue, widget.window.layout.keptQueues.at(queue.project));

  Widget _card(BuildContext context, String id) {
    final queue = _queueOf(id);
    if (queue == null) return const SizedBox.shrink();
    final key = _cardKey(id);
    final paint = _paintNow(queue);
    final theme = Theme.of(context);
    final tint = paint.colour(theme.brightness);
    return QueueHoverCard(
      queue: queue,
      now: clock.now(),
      tint: tint,
      ground: tintedGround(theme, tint),
      picker: _pickerFor != key
          ? null
          : sectionPalette(
              context,
              id: key,
              paint: paint,
              onPick: (hue) {
                setState(() => _pickerFor = null);
                widget.window.setQueueColour(queue.project, queue.name, hue);
                widget.onCardChanged?.call();
              },
            ),
    );
  }

  RowCardActions _actions(String id) => RowCardActions((context) {
    final queue = _queueOf(id);
    if (queue == null) return const [];
    final words = AppLocalizations.of(context)!;
    // The landings go with the queue of the branch they go into, once nobody
    // stands in any branch's; another branch's queue goes by itself.
    final landings = queue.branch != null;
    final remove = landings && queue.landing == null ? null : widget.onRemove;
    final busy = landings
        ? (widget.queues ?? const <ProjectQueue>[]).any(
            (each) =>
                each.project == queue.project &&
                each.branch != null &&
                each.busy,
          )
        : queue.busy;
    final key = _cardKey(id);
    return [
      sectionColourAction(
        context,
        id: key,
        paint: _paintNow(queue),
        onPressed: () {
          setState(() => _pickerFor = _pickerFor == key ? null : key);
          widget.onCardChanged?.call();
        },
      ),
      ?_desks[id]?.holdCardButton(context),
      if (remove != null)
        RowAction.sign(
          key: Key('queue-remove-$id'),
          sign: AgentMark(
            AgentSign.bin,
            color: Theme.of(context).colorScheme.error,
          ),
          tooltip: switch ((landings, busy)) {
            (true, true) => words.landingRemoveBusy,
            (true, false) => words.landingRemove,
            (false, true) => words.queueRemoveBusy,
            (false, false) => words.queueRemove,
          },
          act: const Act(OwnerAction.loadPress, what: ActOf.queueRemove),
          onPressed: busy || (widget.leaving?.call(id) ?? false)
              ? null
              : () => remove(queue),
        ),
    ];
  });
}

/// What is run before a merge, in a proposal and on the card.
String _checkWords(AppLocalizations words, LandingRule landing) =>
    switch (landing.check) {
      final check? => words.landingCheck(check),
      null => words.landingUnchecked,
    };

/// Everything the block knows of a queue: what it is for, its places, the
/// owner's hold, and by what they allowed it.
class QueueHoverCard extends StatelessWidget {
  const QueueHoverCard({
    super.key,
    required this.queue,
    required this.now,
    this.tint,
    this.ground,
    this.picker,
  });

  final ProjectQueue queue;
  final DateTime now;

  /// As [SectionHoverCard]'s.
  final Color? tint;
  final Color? ground;
  final Widget? picker;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = cardTheme(Theme.of(context), tint);
    final plain = theme.textTheme.bodySmall;
    final quiet = plain?.copyWith(color: cardQuietColour(theme));
    const gap = SizedBox(height: 6);
    final desk = queue.desk;
    final allowed = queue.allowed;
    final when = formatTimeNearWithYear(words, allowed.at, now: now);
    final landing = queue.landing;
    final waiting = desk.waiting.isEmpty
        ? null
        : Text(
            words.queueCardWaiting(
              desk.taken,
              desk.places,
              desk.waiting.length,
            ),
            style: plain,
          );
    Widget surface(List<Widget> children) => Theme(
      data: theme,
      child: HoverCardSurface(
        ground: ground,
        children: [
          ...children,
          if (picker case final picker?) ...[gap, picker],
        ],
      ),
    );
    if (queue.branch != null && landing == null) {
      return surface([
        Text(queue.title, style: theme.textTheme.titleSmall),
        Text(words.landingBranch, style: quiet),
        gap,
        ?waiting,
        if (desk.held) Text(words.queueHeldHint, style: plain),
        Text(words.landingCardGoes, style: plain),
      ]);
    }
    return surface([
      Text(queue.title, style: theme.textTheme.titleSmall),
      Text(
        landing == null ? queue.purpose : words.landingCardDefault,
        style: quiet,
      ),
      gap,
      if (landing != null) ...[
        Text(words.landingCardBy(landing.by.name), style: plain),
        Text(_checkWords(words, landing), style: plain),
        ?waiting,
      ] else
        waiting ??
            Text(
              desk.taken == 0
                  ? words.queueCardFree(desk.places)
                  : words.queueCardPlaces(desk.taken, desk.places),
              style: plain,
            ),
      if (desk.held) Text(words.queueHeldHint, style: plain),
      gap,
      Text(switch ((landing, allowed.words)) {
        (null, null) => words.queueCardPressed(when),
        (null, _) => words.queueCardAllowed(when),
        (_, null) => words.landingCardPressed(when),
        (_, _) => words.landingCardAllowed(when),
      }, style: plain),
      if (allowed.words case final said?)
        Text(words.queueCardWords(said), style: quiet),
      if (allowed.sessionName case final who?)
        Text(words.queueCardAsked(who), style: quiet),
    ]);
  }
}

/// What a press on the row about queues of other programs does (task 610).
class OutsideHintCard extends StatelessWidget {
  const OutsideHintCard({super.key});

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final plain = theme.textTheme.bodySmall;
    return HoverCardSurface(
      children: [
        Text(words.outsideHintTitle, style: theme.textTheme.titleSmall),
        const SizedBox(height: 4),
        Text(words.outsideHintWhat, style: plain),
        const SizedBox(height: 6),
        Text(
          words.outsideHintPress,
          style: plain?.copyWith(color: cardQuietColour(theme)),
        ),
      ],
    );
  }
}
