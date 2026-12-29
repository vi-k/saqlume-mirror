import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';

import '../../agents/desk/command_line.dart';
import '../../app/action_log.dart';
import '../../app/app_controller.dart' show QueueProblem;
import '../../app/formatting.dart';
import '../../app/outside_queue_answer.dart';
import '../../app/outside_queue_command.dart';
import '../../app/outside_queues.dart';
import '../../core/model/agent_session.dart';
import '../../core/model/outside_queue.dart';
import '../../core/model/project_queue.dart';
import '../../core/model/settings.dart' show defaultConsentArmDelay;
import '../../l10n/app_localizations.dart';
import '../../shared/window_measure.dart';
import '../block_fold.dart';
import '../compact_block.dart';
import '../hover_card.dart';
import 'agent_marks.dart';
import 'agents_block.dart' show panelLabel;
import 'ask_buttons.dart';
import 'load_desk_rows.dart' show LoadPlaceKind, LoadPlaceMark;
import 'run_place.dart';
import 'session_sections.dart' show sessionNameColour;
import 'vendor_mark.dart';

/// The keys of the cards of this block begin so.
const outsideKeyPrefix = 'outside:';

/// The queues other programs keep, shown by commands the owner allowed (task
/// 604): what sessions ask about them, and each with what runs in it and what
/// waits, by the last answer of its command ([OutsideQueues]).
///
/// It stands for as long as one is allowed or asked for: the owner's words of
/// 2026-12-29, «блок cluster пусть не исчезает, но показывает, что он пуст».
class OutsideQueuesBlock extends StatefulWidget {
  const OutsideQueuesBlock({
    super.key,
    required this.queues,
    required this.stateOf,
    this.proposals = const [],
    this.problems = const {},
    this.agents = const [],
    this.sessionOf,
    this.link,
    this.home = '',
    this.answered,
    this.leaving,
    this.onAnswer,
    this.onRemove,
    this.onDismissProblem,
    this.armDelay = defaultConsentArmDelay,
    this.onHover,
    this.cardFor,
    this.onCardChanged,
    this.onCloseCard,
  });

  final List<OutsideQueue> queues;

  /// What is known of the queue of a name; null for nothing yet.
  final OutsideQueueState? Function(String name) stateOf;

  /// Everything sessions ask about queues: the projects' are left out here.
  final List<QueueProposal> proposals;

  /// What a removal or an answer could not do, as [QueuesBlock.problems].
  final Map<String, QueueProblem> problems;

  /// The rows of the panel, for the sessions the answers name.
  final List<AgentSession> agents;
  final AgentSession? Function(String id)? sessionOf;
  final SessionRowLink? link;
  final String home;

  /// Whether the owner's answer to the proposal of an id is on its way.
  final bool Function(String id)? answered;

  /// Whether the queue of an id ([queueId]) is being taken off.
  final bool Function(String id)? leaving;
  final void Function(QueueProposal proposal, {required bool allow})? onAnswer;
  final void Function(String name)? onRemove;
  final void Function(String id)? onDismissProblem;
  final Duration armDelay;

  /// The panel's card beside a row, as `LoadDeskBlock.onHover`.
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

  static bool ownsKey(String? key) =>
      key?.startsWith(outsideKeyPrefix) ?? false;

  bool get cardOpen => ownsKey(cardFor);

  @override
  State<OutsideQueuesBlock> createState() => _OutsideQueuesBlockState();
}

class _OutsideQueuesBlockState extends State<OutsideQueuesBlock> {
  /// The keys drawn last: the open card closes once its row is not among them.
  final _drawn = <String>{};
  bool _cardLookPending = false;
  final _places = RunPlaces();

  @override
  void didUpdateWidget(OutsideQueuesBlock old) {
    super.didUpdateWidget(old);
    if (widget.cardOpen) widget.onCardChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final asked = [
      for (final proposal in widget.proposals)
        if (proposal.ofOutside) proposal,
    ];
    final homes = {
      for (final queue in widget.queues) queueId('', queue.name),
      for (final proposal in asked) proposal.id,
    };
    // A sentence of a queue or a proposal that is gone stands at the top.
    final lost = {
      for (final MapEntry(:key, :value) in widget.problems.entries)
        if (value.project.isEmpty && !homes.contains(key)) key: value.said,
    };
    // What can stand over a proposal's buttons: they move when it changes.
    final over = [
      for (final MapEntry(:key, :value) in lost.entries) '$key $value',
      for (final each in asked) '${each.id} ${widget.problems[each.id]?.said}',
    ].join('\n');
    final folded = BlockFold.take(context)?.folded ?? false;
    return LayoutBuilder(
      builder: (context, box) {
        _drawn.clear();
        final room = sectionHeadingRoom(
          box.maxWidth,
          EdgeInsets.zero,
          WindowMeasure.of(context),
        );
        final rows = <CompactEntry>[
          for (final MapEntry(:key, :value) in lost.entries)
            _problem(context, key, value),
          for (final proposal in asked)
            _proposal(context, words, proposal, over: over),
          for (final queue in widget.queues)
            _queue(context, words, queue, room),
        ];
        if (widget.cardOpen && !_drawn.contains(widget.cardFor)) _lookAtCard();
        return CompactBlock(
          title: words.blockOutsideQueues,
          titleEnd: folded ? _inShort(words) : null,
          empty: '',
          sectionReach: agentsSectionReach,
          rows: rows,
        );
      },
    );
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
    final command = proposal.outside ?? proposal.outsideWas ?? '';
    final was = proposal.outsideWas;
    return CompactSection(
      id: 'queue-ask-${proposal.id}',
      label: words.outsideAskTitle(proposal.kind.name, proposal.name),
      folds: false,
      tint: askTint,
      byOwner: true,
      wraps: true,
      colour: theme.brightness == Brightness.light ? askWords : null,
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
          label: proposal.kind == QueueProposalKind.remove
              ? words.outsideAskRan
              : words.outsideAskRuns,
          small: true,
          wraps: true,
          onTap: row == null || link == null
              ? null
              : acted(
                  Act(OwnerAction.sessionOpen, session: row),
                  () => link.open(row.id),
                ),
        ),
        // Whole, however long: this is what the owner allows.
        CompactRow(
          key: ValueKey('queue-ask-command-${proposal.id}'),
          label: shellLine(command),
          wraps: true,
        ),
        if (was != null && was != command)
          CompactRow(
            key: ValueKey('queue-ask-was-${proposal.id}'),
            label: words.outsideAskWas(shellLine(was)),
            small: true,
            dimmed: true,
            wraps: true,
          ),
        if (widget.problems[proposal.id] case final problem?)
          _problem(context, proposal.id, problem.said),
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

  static String _keyOf(String name) => '$outsideKeyPrefix$name';

  CompactSection _queue(
    BuildContext context,
    AppLocalizations words,
    OutsideQueue queue,
    double room,
  ) {
    final theme = Theme.of(context);
    final key = _keyOf(queue.name);
    final state = widget.stateOf(queue.name) ?? const OutsideQueueState();
    final id = queueId('', queue.name);
    final answer = state.answer;
    final trouble = state.trouble;
    final faded = trouble != null;
    final jobs = _jobsOf(queue.name, answer);
    final running = [
      for (final job in jobs)
        if (job.running) job,
    ];
    final waiting = [
      for (final job in jobs)
        if (!job.running) job,
    ];
    final taken = answer?.takenUnnamed ?? const [];
    final then = state.answeredAt;
    CompactRow note(String name, String said, {bool startsGroup = false}) =>
        CompactRow(
          key: ValueKey('$key/$name'),
          label: said,
          small: true,
          dimmed: true,
          wraps: true,
          startsGroup: startsGroup,
        );
    return CompactSection(
      id: key,
      label: queue.name,
      folds: false,
      mark: AgentMark(
        AgentSign.queue,
        size: 12,
        color: theme.colorScheme.onSurfaceVariant,
      ),
      onHover: _hover(
        key,
        (context) => _card(context, queue.name),
        RowCardActions((context) => _actions(context, queue.name)),
      ),
      actions: [
        if (_said(context, words, queue.name, state, room)
            case final said?) ...[
          Text(said, maxLines: 1, style: _headingStyle(theme)),
          const SizedBox(width: _saidGap),
        ],
      ],
      entries: [
        if (widget.problems[id] case final problem?)
          _problem(context, id, problem.said),
        if (trouble != null)
          CompactRow(
            key: ValueKey('$key/trouble'),
            label: outsideTroubleWords(
              words,
              trouble,
              since: then,
              now: clock.now(),
              over: jobs.isNotEmpty,
            ),
            failure: true,
            wraps: true,
          ),
        if (trouble != null &&
            trouble is! OutsideAway &&
            then != null &&
            jobs.isNotEmpty)
          note(
            'then',
            words.outsideThen(formatTimeNear(words, then, now: clock.now())),
          ),
        for (final (at, job) in running.indexed)
          _job(context, words, job, number: at + 1, faded: faded),
        if (taken.isNotEmpty && jobs.isNotEmpty)
          note('taken', words.outsideTakenRow(taken.join(', '))),
        if (answer != null && answer.moreWaiting)
          note('more', words.outsideMore, startsGroup: true),
        for (final (at, job) in waiting.indexed)
          _job(
            context,
            words,
            job,
            number: answer!.moreWaiting ? null : at + 1,
            faded: faded,
            groupLabel: at == 0 && !answer.moreWaiting
                ? words.loadDeskWaitingGroup
                : null,
          ),
        if (answer?.cut ?? false) note('cut', words.outsideCut),
      ],
    );
  }

  static TextStyle? _headingStyle(ThemeData theme) => theme.textTheme.labelSmall
      ?.copyWith(color: theme.colorScheme.onSurfaceVariant);

  static const double _saidGap = 6;

  /// The least of a name that still tells one queue from another.
  static const double _leastName = 48;

  /// What stands on the heading at the right: the first of the ways to say it
  /// that leaves the name its room, or nothing.
  String? _said(
    BuildContext context,
    AppLocalizations words,
    String name,
    OutsideQueueState state,
    double room,
  ) {
    final theme = Theme.of(context);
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

    final left =
        room -
        math.min(_leastName, wide(name, theme.textTheme.bodySmall)) -
        _saidGap;
    for (final way in _waysToSay(words, state)) {
      if (wide(way, _headingStyle(theme)) <= left) return way;
    }
    return null;
  }

  /// What the queues' headings say, for the block's own while they are folded
  /// away: the jobs of all together, then what is wrong with any or taken by
  /// something not named.
  String? _inShort(AppLocalizations words) {
    final states = [
      for (final queue in widget.queues) ?widget.stateOf(queue.name),
    ];
    if (states case [final only]) {
      return switch (_waysToSay(words, only)) {
        [final said, ...] => '· $said',
        [] => null,
      };
    }
    var running = 0;
    var waiting = 0;
    var more = false;
    final besides = <String>{};
    final still = <String>{};
    for (final state in states) {
      final answer = state.answer;
      final idle = answer == null || answer.empty;
      if (state.trouble != null ||
          (idle && (answer?.takenUnnamed.isNotEmpty ?? false))) {
        besides.addAll(_waysToSay(words, state));
      } else if (idle) {
        still.addAll(_waysToSay(words, state));
      } else {
        running += answer.runningInAll;
        waiting += answer.waitingInAll;
        more |= answer.moreWaiting;
      }
    }
    final jobs = _counts(words, running, waiting, more: more);
    final parts = [...jobs, ...besides];
    final said = parts.isEmpty ? still : parts;
    return said.isEmpty ? null : '· ${said.join(' · ')}';
  }

  List<String> _counts(
    AppLocalizations words,
    int running,
    int waiting, {
    required bool more,
  }) => [
    if (running > 0) words.outsideRunning(running),
    if (more)
      words.outsideWaitingMore(waiting)
    else if (waiting > 0)
      words.deviceQueueWaiting(waiting),
  ];

  List<String> _waysToSay(AppLocalizations words, OutsideQueueState state) {
    switch (state.trouble) {
      case OutsideAway():
        return [words.outsideOff];
      case OutsideBroken() || OutsideMisread():
        return [words.outsideError];
      case null:
    }
    final answer = state.answer;
    if (answer == null) return [if (state.slow) words.outsideSlow];
    final parts = _counts(
      words,
      answer.runningInAll,
      answer.waitingInAll,
      more: answer.moreWaiting,
    );
    if (parts.isNotEmpty) return [parts.join(' · '), parts.first];
    final taken = answer.takenUnnamed;
    return [
      if (taken.isEmpty)
        words.outsideEmpty
      else
        words.outsideTaken(taken.join(', ')),
    ];
  }

  /// The jobs of [answer] with a key each. One keeps it from waiting to
  /// running, and its card stays; two of one id are told apart.
  List<_Job> _jobsOf(String queue, OutsideAnswer? answer) {
    if (answer == null) return const [];
    final met = <String, int>{};
    _Job keyed(OutsideJob job, {required bool running, int? position}) {
      final again = met.update(job.id, (count) => count + 1, ifAbsent: () => 0);
      return (
        key:
            '${_keyOf(queue)}/job/${job.id}'
            '${again == 0 ? '' : '\u0000$again'}',
        job: job,
        running: running,
        position: position,
      );
    }

    return [
      for (final job in answer.running) keyed(job, running: true),
      for (final (at, job) in answer.waiting.indexed)
        keyed(
          job,
          running: false,
          position: answer.moreWaiting ? null : at + 1,
        ),
    ];
  }

  CompactRow _job(
    BuildContext context,
    AppLocalizations words,
    _Job keyed, {
    required int? number,
    required bool faded,
    String? groupLabel,
  }) {
    final theme = Theme.of(context);
    final (:key, :job, :running, position: _) = keyed;
    final row = _rowOf(job);
    final link = widget.link;
    final place = switch (job.place) {
      final place? => running ? place : words.outsideTo(place),
      null when !running && job.anyPlace => words.outsideToAny,
      null => null,
    };
    return CompactRow(
      key: ValueKey(key),
      faded: faded,
      mark: number == null
          ? null
          : LoadPlaceMark(
              number,
              kind: running ? LoadPlaceKind.running : LoadPlaceKind.queue,
            ),
      lead: _whoOf(words, job, row),
      leadIsSession: true,
      leadColour: sessionNameColour(context, row?.id),
      nameMark: switch (row) {
        final row? when VendorMark.draws(row.vendor) => VendorMark(
          row.vendor,
          color: programMarkColour(theme, row.vendor),
          size:
              VendorMark.sideOf(row.vendor) *
              VendorMark.scaleBeside(
                smaller(theme, theme.textTheme.bodySmall)?.fontSize,
              ),
        ),
        _ => null,
      },
      label: job.title,
      startsGroup: groupLabel != null,
      groupLabel: groupLabel,
      lit: widget.cardFor == key,
      trailing: place == null
          ? null
          : Text(
              place,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: quieted(theme, theme.textTheme.bodySmall),
            ),
      onTap: row == null || link == null
          ? null
          : acted(
              Act(OwnerAction.sessionOpen, session: row),
              () => link.open(row.id),
            ),
      onHover: _hover(key, (context) => _jobCard(context, key)),
    );
  }

  /// The row of the session that sent [job], if it is still in the panel.
  AgentSession? _rowOf(OutsideJob job) {
    final session = job.session;
    if (session == null) return null;
    for (final row in widget.agents) {
      if (row.vendor.name == session.agent &&
          (row.knownConversationId == session.id ||
              row.threadId == session.id)) {
        return widget.sessionOf?.call(row.id) ?? row;
      }
    }
    return null;
  }

  /// Whose the job is; null for one sent from elsewhere.
  String? _whoOf(AppLocalizations words, OutsideJob job, AgentSession? row) =>
      switch ((row, job.session)) {
        (final row?, _) => panelLabel(row),
        (null, final session?) => session.name ?? words.outsideClosed,
        (null, null) when job.folder != null => words.queueTerminal,
        (null, null) => null,
      };

  /// The project of whoever sent [job], by its row, or by the folder told
  /// where there is none: a row says no project of a session in the main
  /// checkout, only its folder.
  String? _projectOf(OutsideJob job, AgentSession? row) {
    if (row?.project case final project?) return folderName(project);
    final folder = row?.cwd ?? job.folder;
    if (folder == null) return null;
    final path = folder == '~' || folder.startsWith('~/')
        ? '${widget.home}${folder.substring(1)}'
        : folder;
    // Another computer's folder may be written in its own way.
    return visibleText(
      path.startsWith('/') ? _places.of(path).project : folderName(path),
    );
  }

  // --- The cards ------------------------------------------------------------

  void Function(bool inside, Rect rect)? _hover(
    String key,
    WidgetBuilder card, [
    RowCardActions? actions,
  ]) {
    _drawn.add(key);
    final hover = widget.onHover;
    if (hover == null) return null;
    return (inside, rect) => hover(
      inside ? key : null,
      rect,
      inside ? card : null,
      inside ? actions : null,
    );
  }

  OutsideQueue? _named(String name) =>
      widget.queues.where((queue) => queue.name == name).firstOrNull;

  Widget _card(BuildContext context, String name) => switch (_named(name)) {
    final queue? => OutsideQueueHoverCard(queue: queue, now: clock.now()),
    null => const SizedBox.shrink(),
  };

  List<Widget> _actions(BuildContext context, String name) {
    final remove = widget.onRemove;
    if (remove == null || _named(name) == null) return const [];
    return [
      RowAction.sign(
        key: Key('outside-remove-$name'),
        sign: AgentMark(
          AgentSign.bin,
          color: Theme.of(context).colorScheme.error,
        ),
        tooltip: AppLocalizations.of(context)!.outsideRemove,
        act: const Act(OwnerAction.loadPress, what: ActOf.queueRemove),
        onPressed: widget.leaving?.call(queueId('', name)) ?? false
            ? null
            : () => remove(name),
      ),
    ];
  }

  Widget _jobCard(BuildContext context, String key) {
    for (final queue in widget.queues) {
      for (final keyed in _jobsOf(
        queue.name,
        widget.stateOf(queue.name)?.answer,
      )) {
        if (keyed.key != key) continue;
        final words = AppLocalizations.of(context)!;
        final row = _rowOf(keyed.job);
        return OutsideJobHoverCard(
          job: keyed.job,
          running: keyed.running,
          position: keyed.position,
          who: _whoOf(words, keyed.job, row),
          colour: sessionNameColour(context, row?.id),
          project: _projectOf(keyed.job, row),
          now: clock.now(),
        );
      }
    }
    return const SizedBox.shrink();
  }
}

typedef _Job = ({String key, OutsideJob job, bool running, int? position});

/// Why the last asking of a queue gave no answer, for the owner; [since] is
/// when the last good one came, and with [over] its jobs stand below.
String outsideTroubleWords(
  AppLocalizations words,
  OutsideTrouble trouble, {
  required DateTime? since,
  required DateTime now,
  bool over = false,
}) => switch (trouble) {
  OutsideAway() when since != null && over => words.outsideAwayThen(
    formatTimeNear(words, since, now: now),
  ),
  OutsideAway() when since != null => words.outsideAwaySince(
    formatTimeNear(words, since, now: now),
  ),
  OutsideAway() => words.outsideAway,
  OutsideBroken(:final said) => switch (said) {
    OutsideEnded(:final code, :final trouble?) => words.outsideExited(
      code,
      trouble,
    ),
    OutsideEnded(:final code) => words.outsideExitedSilent(code),
    OutsideLate() => words.outsideLate(OutsideCommand.answersIn.inSeconds),
    OutsideTooLong() => words.outsideTooLong(
      OutsideCommand.maximumOutput ~/ 1024,
    ),
    OutsideNotStarted(:final reason) => words.outsideNotStarted(reason),
  },
  OutsideMisread(:final fault) => switch (fault.line) {
    final line? => words.outsideNotJson(line),
    null => words.outsideMisread(
      // `time` is a word of the message format itself.
      fault.need == OutsideNeed.time ? 'moment' : fault.need.name,
      fault.path.isEmpty ? words.outsideWhole : fault.path,
    ),
  },
};

/// Everything a queue's answer says of one job.
class OutsideJobHoverCard extends StatelessWidget {
  const OutsideJobHoverCard({
    super.key,
    required this.job,
    required this.running,
    required this.now,
    this.position,
    this.who,
    this.colour,
    this.project,
  });

  final OutsideJob job;
  final bool running;

  /// Its number among the waiting; null when that is not known.
  final int? position;
  final String? who;
  final Color? colour;
  final String? project;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final plain = theme.textTheme.bodySmall;
    final quiet = plain?.copyWith(color: cardQuietColour(theme));
    const gap = SizedBox(height: 6);
    return HoverCardSurface(
      children: [
        if (who case final who?)
          Text(who, style: theme.textTheme.titleSmall?.copyWith(color: colour)),
        if (project case final project?)
          Text(project, style: cardPathStyle(theme)),
        if (who != null || project != null) gap,
        Text(job.title, style: plain),
        gap,
        Text(switch ((running, job.place, position)) {
          (true, final place?, _) => words.outsideCardRuns(place, job.id),
          (true, null, _) => words.outsideCardRunsHere(job.id),
          (false, _, final position?) => words.outsideCardWaits(
            position,
            job.id,
          ),
          (false, _, null) => words.outsideCardWaitsSomewhere(job.id),
        }, style: plain),
        if (!running)
          if (job.place case final place?)
            Text(words.outsideCardAsks(place), style: plain)
          else if (job.anyPlace)
            Text(words.outsideCardAsksAny, style: plain),
        if (job.sent case final sent?)
          Text(
            words.outsideCardSent(
              formatTimeNearWithYear(words, sent, now: now),
            ),
            style: plain,
          ),
        if (who == null) Text(words.outsideCardNobody, style: quiet),
      ],
    );
  }
}

/// What a queue shown and not kept is: its command, and who allowed it.
class OutsideQueueHoverCard extends StatelessWidget {
  const OutsideQueueHoverCard({
    super.key,
    required this.queue,
    required this.now,
  });

  final OutsideQueue queue;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final plain = theme.textTheme.bodySmall;
    final quiet = plain?.copyWith(color: cardQuietColour(theme));
    const gap = SizedBox(height: 6);
    final allowed = queue.allowed;
    return HoverCardSurface(
      children: [
        Text(queue.name, style: theme.textTheme.titleSmall),
        Text(words.outsideCardWhat, style: quiet),
        gap,
        Text(shellLine(queue.command), style: plain),
        gap,
        Text(
          words.queueCardPressed(
            formatTimeNearWithYear(words, allowed.at, now: now),
          ),
          style: plain,
        ),
        if (allowed.sessionName case final who?)
          Text(words.queueCardAsked(who), style: quiet),
      ],
    );
  }
}
