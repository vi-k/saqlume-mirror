import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show listEquals, mapEquals;
import 'package:flutter/services.dart' show SystemSound, SystemSoundType;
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
import '../../window/shown_project.dart';
import '../block_fold.dart' show BlockNamesProject;
import '../compact_block.dart';
import '../hover_card.dart';
import 'agent_marks.dart';
import 'agents_block.dart' show panelLabel;
import 'load_desk_rows.dart';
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
class QueuesBlock extends StatefulWidget {
  const QueuesBlock({
    super.key,
    required this.shown,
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
  });

  /// Says whose project the centre shows ([ShownProject.queueProject]).
  final ShownProject shown;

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
    listenable: widget.shown,
    builder: (context, _) {
      final words = AppLocalizations.of(context)!;
      final project = widget.shown.queueProject;
      final shown = queuesInOrder(widget.queues, project);
      _follow(shown);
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
      final rows = [
        for (final MapEntry(:key, :value) in lost.entries)
          _problem(context, key, value),
        for (final proposal in asked)
          _proposal(context, words, proposal, over: over),
        for (final queue in shown) _queue(context, words, queue),
      ];
      // On a tab that is not about the console's project the block says whose
      // queues these are.
      final title = project != null && BlockNamesProject.of(context)
          ? words.queuesOf(project.split('/').last)
          : words.blockQueues;
      final note = project == null
          ? words.blockNoConsole
          : widget.queues == null
          ? words.queuesOldHelper
          : rows.isEmpty
          ? words.queuesNone
          : null;
      if (note != null) {
        return CompactBlock.body(title: title, body: BlockNote(note));
      }
      return CompactBlock(
        title: title,
        empty: '',
        sectionReach: agentsSectionReach,
        rows: rows,
      );
    },
  );

  /// Hands every queue of [shown] its newest desk, and looks whether the row
  /// of the open card is still there.
  void _follow(List<ProjectQueue> shown) {
    final ids = {for (final queue in shown) queue.id};
    _desks.removeWhere((id, _) => !ids.contains(id));
    for (final queue in shown) {
      final presses = widget.presses?.call(queue);
      final stop = widget.onStop;
      final view = LoadDeskView(
        desk: queue.desk,
        queue: queue.id,
        ofBranch: queue.branch != null,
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
      for (final MapEntry(key: id, value: rows) in _desks.entries) ...[
        _cardKey(id),
        ...rows.keys,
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
      tint: _askTint,
      byOwner: true,
      wraps: true,
      // On the light band the tint itself is too pale for words.
      colour: theme.brightness == Brightness.light ? _askWords : null,
      entries: [
        CompactRow(
          key: ValueKey('queue-ask-what-${proposal.id}'),
          lead: switch (row) {
            final row? => panelLabel(row),
            null when proposal.foreign => words.queueForeignSession,
            null => proposal.sessionName ?? words.queueAskUnknown,
          },
          leadIsSession: true,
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
          trailingAction: _AskButtons(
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

  CompactSection _queue(
    BuildContext context,
    AppLocalizations words,
    ProjectQueue queue,
  ) {
    final rows = _desks[queue.id]!;
    final desk = queue.desk;
    final theme = Theme.of(context);
    final hover = widget.onHover;
    final key = _cardKey(queue.id);
    final said = widget.problems[queue.id];
    return CompactSection(
      id: key,
      label: queue.title,
      mark: queue.branch == null
          ? null
          : AgentMark(
              AgentSign.branch,
              size: 12,
              color: theme.colorScheme.onSurfaceVariant,
            ),
      folds: false,
      onHover: hover == null
          ? null
          : (inside, rect) => hover(
              inside ? key : null,
              rect,
              inside ? (context) => _card(context, queue.id) : null,
              inside ? _actions(queue.id) : null,
            ),
      actions: [
        if (rows.heldSign(context) case final held?) ...[
          held,
          const SizedBox(width: 5),
        ],
        Text(
          desk.taken == 0 && desk.waiting.isEmpty && !desk.held
              ? words.loadDeskFree(desk.free, desk.places)
              : words.loadDeskTaken(desk.taken, desk.places) +
                    (desk.waiting.isEmpty
                        ? ''
                        : words.loadDeskWaiting(desk.waiting.length)),
          maxLines: 1,
          style: quieted(theme, theme.textTheme.labelSmall),
        ),
        const SizedBox(width: 3),
        ?rows.holdButton(context),
      ],
      entries: [
        CompactRow(
          key: ValueKey('$key/purpose'),
          label: _purpose(words, queue),
          small: true,
          dimmed: true,
          wraps: true,
        ),
        if (said != null) _problem(context, queue.id, said.said),
        ...rows.entries(context),
      ],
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

  Widget _card(BuildContext context, String id) => switch (_queueOf(id)) {
    final queue? => QueueHoverCard(queue: queue, now: clock.now()),
    null => const SizedBox.shrink(),
  };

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
    return [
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

/// The ground of what waits for the owner's press, and its words in the light
/// theme.
const _askTint = Color(0xFFE0912F);
const _askWords = Color(0xFF7A4A00);

/// «Decline» and «Allow» under what a session asks. They take no press for
/// [armDelay] after they came, what stands over them changed or they moved on
/// screen: a press meant for what stood there must not land on «Allow».
class _AskButtons extends StatefulWidget {
  const _AskButtons({
    required this.id,
    required this.over,
    required this.armDelay,
    required this.onAnswer,
  });

  final String id;
  final String over;
  final Duration armDelay;

  /// Null while the answer is on its way: both stand at rest.
  final void Function(bool allow)? onAnswer;

  @override
  State<_AskButtons> createState() => _AskButtonsState();
}

class _AskButtonsState extends State<_AskButtons> {
  var _armed = false;
  Timer? _arming;

  /// Whether the press going on began before the buttons were armed: it is
  /// refused however long it is held.
  var _tooSoon = false;

  /// Where the buttons stood on screen after the last frame.
  Offset? _stood;

  @override
  void initState() {
    super.initState();
    _arm();
    _watchPlace();
  }

  /// Arms the buttons anew once a frame drew them elsewhere: whatever came or
  /// went above, in this block or in another of the tab, the pointer now rests
  /// on a button it was not aimed at. Asks for no frame of its own.
  void _watchPlace() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted) return;
    if (context.findRenderObject() case final RenderBox box
        when box.attached && box.hasSize) {
      final at = box.localToGlobal(Offset.zero);
      if (_stood case final stood? when stood != at) _arm();
      _stood = at;
    }
    _watchPlace();
  });

  @override
  void didUpdateWidget(_AskButtons old) {
    super.didUpdateWidget(old);
    if (old.over != widget.over) _arm();
  }

  @override
  void dispose() {
    _arming?.cancel();
    super.dispose();
  }

  void _arm() {
    _armed = false;
    _arming?.cancel();
    _arming = Timer(widget.armDelay, () => _armed = true);
  }

  void _pressBegan(PointerDownEvent _) => _tooSoon = !_armed;

  /// After the button was told of the press, which this event does too. A key
  /// presses a button without a pointer, and has only [_armed] to ask.
  void _pressEnded(PointerEvent _) => scheduleMicrotask(() => _tooSoon = false);

  void _press(bool allow) {
    if (!_armed || _tooSoon) {
      unawaited(SystemSound.play(SystemSoundType.alert));
      return;
    }
    widget.onAnswer?.call(allow);
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final style = ButtonStyle(
      visualDensity: VisualDensity.compact,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      minimumSize: const WidgetStatePropertyAll(Size(0, 24)),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 10),
      ),
      textStyle: WidgetStatePropertyAll(
        Theme.of(context).textTheme.labelMedium,
      ),
    );
    final atRest = widget.onAnswer == null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Listener(
        onPointerDown: _pressBegan,
        onPointerUp: _pressEnded,
        onPointerCancel: _pressEnded,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            OutlinedButton(
              key: Key('queue-decline-${widget.id}'),
              style: style,
              onPressed: atRest
                  ? null
                  : acted(
                      const Act(
                        OwnerAction.loadPress,
                        what: ActOf.queueAnswer,
                        on: false,
                      ),
                      () => _press(false),
                    ),
              child: Text(words.queueDecline),
            ),
            const SizedBox(width: 6),
            FilledButton(
              key: Key('queue-allow-${widget.id}'),
              style: style,
              onPressed: atRest
                  ? null
                  : acted(
                      const Act(
                        OwnerAction.loadPress,
                        what: ActOf.queueAnswer,
                        on: true,
                      ),
                      () => _press(true),
                    ),
              child: Text(words.queueAllow),
            ),
          ],
        ),
      ),
    );
  }
}

/// Everything the block knows of a queue: what it is for, its places, the
/// owner's hold, and by what they allowed it.
class QueueHoverCard extends StatelessWidget {
  const QueueHoverCard({super.key, required this.queue, required this.now});

  final ProjectQueue queue;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final plain = theme.textTheme.bodySmall;
    final quiet = plain?.copyWith(color: cardQuietColour(theme));
    const gap = SizedBox(height: 6);
    final desk = queue.desk;
    final allowed = queue.allowed;
    final when = formatTimeNearWithYear(words, allowed.at, now: now);
    final landing = queue.landing;
    if (queue.branch != null && landing == null) {
      return HoverCardSurface(
        children: [
          Text(queue.title, style: theme.textTheme.titleSmall),
          Text(words.landingBranch, style: quiet),
          gap,
          if (desk.held) Text(words.queueHeldHint, style: plain),
          Text(words.landingCardGoes, style: plain),
        ],
      );
    }
    return HoverCardSurface(
      children: [
        Text(queue.title, style: theme.textTheme.titleSmall),
        Text(
          landing == null ? queue.purpose : words.landingCardDefault,
          style: quiet,
        ),
        gap,
        if (landing != null) ...[
          Text(words.landingCardBy(landing.by.name), style: plain),
          Text(_checkWords(words, landing), style: plain),
        ] else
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
      ],
    );
  }
}
