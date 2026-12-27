import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show listEquals, mapEquals;
import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../app/formatting.dart';
import '../../console/project_files.dart' show checkoutOf;
import '../../console/project_history.dart' show projectOf;
import '../../core/model/agent_session.dart';
import '../../core/model/load_desk.dart';
import '../../core/model/load_pause.dart';
import '../../core/model/routine_task.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/sign_beside.dart';
import '../../tracker/tracker_model.dart' show TrackerRef, TrackerRoutineKey;
import '../../tracker/tracker_row_parts.dart'
    show trackerRoutineColour, trackerRoutineSign;
import '../compact_block.dart';
import '../hover_card.dart';
import 'agent_marks.dart';
import 'agents_block.dart' show markMoving, panelLabel;
import 'session_sections.dart' show sessionNameColour;
import 'vendor_mark.dart';

/// The memory a place's share gives, as the heading's hint and the card say
/// it: «16 ГБ», «7.5 ГБ» — a point on any language, as everywhere in the
/// window (`docs/conventions.md`), with no empty tenth, and the number and its
/// unit never on two lines. «16.0 ГБ» put its number on a line of its own on
/// the card (task 150, review 1). The unit and the digits are [formatBytes]'s.
String loadShareMemory(AppLocalizations words, LoadShare share) =>
    loadMemory(words, share.memoryMb);

/// [memoryMb] MiB as [loadShareMemory] says them.
String loadMemory(AppLocalizations words, int memoryMb) {
  final units = words.bytePrefixes.split(' ');
  var value = memoryMb * 1048576.0;
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit += 1;
  }
  final number = formatDecimal(
    value,
    digits: value >= 100 || unit == 0 ? 0 : 1,
  );
  return '$number\u00a0${units[unit]}';
}

/// How long a run of the block goes, as its row says it: «59 мин» under an
/// hour, past it in the larger unit alone, «1 ч», «23 ч», «2 д». At the
/// narrowest panel «1240% · 1 ч 12 мин» is wider than half the row (task 150,
/// review 1, finding 7); the whole time is the card's ([formatDuration]),
/// and the row's is the card's with its smaller unit dropped.
String loadRowLength(AppLocalizations words, Duration length) {
  // Whole minutes as [formatDuration] counts them, so that the row is never
  // an hour ahead of its card.
  final minutes = (length.inSeconds / Duration.secondsPerMinute).round();
  if (minutes < Duration.minutesPerHour) return formatDuration(words, length);
  if (minutes < Duration.minutesPerDay) {
    return words.durationHours(minutes ~/ Duration.minutesPerHour);
  }
  return words.durationDays(minutes ~/ Duration.minutesPerDay);
}

/// Why a free place is not given, for the block and the card of a waiter.
String loadBusyWords(AppLocalizations words, LoadBusy busy) => switch (busy) {
  LoadBusyCores(:final cores, :final of) => words.loadDeskBusy(cores, of),
  LoadBusyMemory() => words.loadDeskBusyMemory,
};

/// How a place's number is drawn in the mark column of the runs block.
enum LoadPlaceKind {
  /// A run holds the place and runs: solid green.
  running,

  /// A run is given the place and has not locked it yet: a green outline.
  taking,

  /// The owner stopped the run, and its wrapper has not exited: solid red.
  stopping,

  /// A run outside the queue holds the place: a quiet outline.
  outside,

  /// Not a place but a run's number in the queue: quiet, with no plate.
  queue,
}

/// A place's number in a small plate, or a waiting run's in the queue: the
/// mark column of the runs block. Drawn here rather than as a sign: a number
/// is words, and its plate says what holds the place.
class LoadPlaceMark extends StatelessWidget {
  const LoadPlaceMark(this.number, {super.key, required this.kind});

  final int number;
  final LoadPlaceKind kind;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ground = theme.brightness;
    final quiet = quieted(theme, theme.textTheme.bodySmall)!.color!;
    final (Color? fill, Color? line, Color ink) = switch (kind) {
      LoadPlaceKind.running => (markMoving(ground), null, Colors.white),
      LoadPlaceKind.taking => (null, markMoving(ground), markMoving(ground)),
      LoadPlaceKind.stopping => (
        theme.colorScheme.error,
        null,
        theme.colorScheme.onError,
      ),
      LoadPlaceKind.outside => (null, quiet, quiet),
      LoadPlaceKind.queue => (null, null, quiet),
    };
    return Center(
      child: Container(
        width: 13,
        height: 13,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: fill,
          border: line == null ? null : Border.all(color: line),
          borderRadius: BorderRadius.circular(3),
        ),
        child: Text(
          '$number',
          style: TextStyle(
            fontSize: 9,
            height: 1,
            fontWeight: FontWeight.w600,
            color: ink,
          ),
        ),
      ),
    );
  }
}

/// The line a row stands under: the first waiter's, the first place's
/// outside the queue, and the first session's run past the queue of each
/// reason (task 150).
enum _Group { standing, waiting, idle, outside, noWrapper, sandbox, notQueued }

/// Why a run stands, in the word its row begins with (task 152): the reason
/// most plain to the owner, and a place when nothing else keeps it.
String loadPauseWord(AppLocalizations words, List<LoadPauseBy> by) =>
    switch (by.firstOrNull) {
      LoadPauseBy.owner => words.loadPausedOwner,
      LoadPauseBy.hot => words.loadPausedHot,
      LoadPauseBy.onBattery => words.loadPausedOnBattery,
      LoadPauseBy.ownerBack => words.loadPausedOwnerBack,
      null => words.loadPausedForPlace,
    };

/// The line of the sessions' runs past the queue for one reason.
_Group _groupOf(LoadRunWhy why) => switch (why) {
  LoadRunWhy.noWrapper => _Group.noWrapper,
  LoadRunWhy.sandbox => _Group.sandbox,
  LoadRunWhy.notQueued => _Group.notQueued,
};

/// Cores as the block says them: «12.4», a point on any language
/// (`docs/conventions.md`, the owner's word of 2026-09-05).
String loadCores(BuildContext context, double cores) =>
    formatDecimal(cores, keepNoughts: true);

/// The heavy runs the helper's load desk hands places to (task 151): who
/// holds a place, who waits for one, what holds a place outside the queue,
/// and the owner's hand on it — the hold in the heading, the stop on a
/// holder's row and card.
///
/// Its rows are the newest desk, under the pointer too: a run that comes
/// stands in its place at once, and one that goes is gone at once — the
/// owner's word of 2026-12-14, «блоку прогонов не особо нужна заморозка».
/// What stays with a row is its card: a run keeps its key ([loadRunKey])
/// waiting and holding, the card is about the row of that key ([cardFor]) and
/// its stop is read by it, and the card closes once the row is gone
/// ([onCloseCard]), rather than show or stop another run.
class LoadDeskBlock extends StatefulWidget {
  const LoadDeskBlock({
    super.key,
    required this.desk,
    this.problems = const {},
    this.underWay,
    this.beat = 0,
    this.sessionOf,
    this.link,
    this.home = '',
    this.onHold,
    this.onStop,
    this.onPause,
    this.onMove,
    this.tasks = const [],
    this.awayReturn = AwayReturn.lower,
    this.onOpenTask,
    this.onDismissProblem,
    this.onHover,
    this.cardFor,
    this.onCardChanged,
    this.onCloseCard,
  });

  /// The desk as the screen shows it, the owner's presses laid over it; null
  /// when the helper keeps none.
  final LoadDesk? desk;

  /// What the presses could not do, by key: `hold`, or a run's token.
  final Map<String, String> problems;

  /// Whether the press of a key waits for its answer.
  final bool Function(String key)? underWay;

  /// Moves while runs hold or wait, so the block is drawn again and their
  /// time with it, with no new desk (R14).
  final int beat;

  /// The panel's row of the session with that id, if it has one: its name
  /// and the sign of its program.
  final AgentSession? Function(String id)? sessionOf;

  /// The way a card reaches a session's row; its `open` is a press on the
  /// row too.
  final SessionRowLink? link;

  /// The owner's home, written `~` on a card.
  final String home;

  /// Holds the queue, or lets it go.
  final void Function(bool held)? onHold;

  /// Stops the run of a holder or one that stands, or kills one stopping
  /// already.
  final void Function(LoadRun run, {required bool kill})? onStop;

  /// Pauses a run by its token, or lets one that stands go on (task 152).
  final void Function(String token, {required bool paused})? onPause;

  /// Moves a waiting run by its token one up in the queue, or one down (task
  /// 526).
  final void Function(String token, {required bool up})? onMove;

  /// The periodic tasks as the helper sums them up: whether the run of one
  /// goes lowered, and what it does once the owner is back.
  final List<RoutineTaskSummary> tasks;

  /// What the settings say of a run once the owner is back; a task's own word
  /// goes before it.
  final AwayReturn awayReturn;

  /// Opens the tab of a periodic task, by its project and number: a press
  /// on the row of its run (task 152).
  /// Opens the tab of a routine whose run a row is.
  final void Function(String project, TrackerRef routine)? onOpenTask;

  final void Function(String key)? onDismissProblem;

  /// The panel's card beside a row: the row's key while the pointer is on
  /// it, null as it leaves.
  final void Function(
    String? key,
    Rect row,
    WidgetBuilder? card,
    RowCardActions? actions,
  )?
  onHover;

  /// The key of the row whose card is open, if the panel's open card is one
  /// of this block's.
  final String? cardFor;

  /// The desk moved while a card of this block is open: draw it again.
  final VoidCallback? onCardChanged;

  /// Closes the panel's card: the row of [cardFor] went from the block. Called
  /// after the frame that drew the block without it, never during a build. A
  /// row that leaves the tree tells the pointer nothing as it goes, and the
  /// card would stand over the row that took its place.
  final VoidCallback? onCloseCard;

  /// Whether [key] is the key of a row of this block.
  static bool ownsKey(String? key) =>
      key != null &&
      (key.startsWith('run:') ||
          key.startsWith('outside:') ||
          key.startsWith('session_run:'));

  bool get cardOpen => ownsKey(cardFor);

  @override
  State<LoadDeskBlock> createState() => _LoadDeskBlockState();
}

class _LoadDeskBlockState extends State<LoadDeskBlock> {
  /// The keys of the rows the block drew last: the open card closes once its
  /// row is not among them. See [LoadDeskBlock.onCloseCard].
  Set<String> _drawn = const {};

  /// Whether a look at the open card's row waits for the end of the frame.
  bool _cardLookPending = false;

  /// The run of the open card as the card opened: the buttons it had then
  /// stand first and keep their places till the card closes, whatever became
  /// of the run, so that no other button comes under a pointer that is on one
  /// of them (task 526).
  LoadDeskRow? _cardOpened;

  /// The project and the checkout of each folder runs were started in, as
  /// git leaves them: read once per folder.
  final Map<String, ({String project, String? copy})> _where = {};

  @override
  void didUpdateWidget(LoadDeskBlock old) {
    super.didUpdateWidget(old);
    if (old.cardFor != widget.cardFor) {
      _cardOpened = switch (widget.cardFor) {
        final key? => _rowOf(key),
        null => null,
      };
    }
    // The card reads the desk as it builds: drawn again when what it reads
    // moved, and only then — a card drawn again draws nothing new otherwise.
    if (widget.cardOpen &&
        (old.desk != widget.desk ||
            old.beat != widget.beat ||
            old.awayReturn != widget.awayReturn ||
            !listEquals(old.tasks, widget.tasks) ||
            !mapEquals(old.problems, widget.problems))) {
      widget.onCardChanged?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final words = AppLocalizations.of(context)!;
    final desk = widget.desk;
    if (desk == null) {
      _drawn = const {};
      if (widget.cardOpen) _lookAtCard();
      return CompactBlock(
        title: words.blockLoadDesk,
        empty: '',
        // One line in the narrowest panel; the whole sentence over it.
        rows: [
          CompactRow(
            key: const ValueKey('load-no-desk'),
            label: words.loadDeskNoDeskShort,
            hint: words.loadDeskNoDesk,
            dimmed: true,
          ),
        ],
      );
    }
    final shown = _shown(desk);
    _drawn = {for (final entry in shown) entry.row.key};
    if (widget.cardOpen && !_drawn.contains(widget.cardFor)) _lookAtCard();
    final rows = _rows(context, words, desk, shown);
    final bypassing = desk.bypassing;
    final hints = [
      if (desk.share case final share?)
        words.loadDeskShareHint(
          desk.places,
          share.cpus,
          loadShareMemory(words, share),
        ),
      if (bypassing > 0) words.loadDeskBypassingHint(bypassing),
    ];
    final heading = (
      // «Free» only for an idle desk the owner does not hold: beside
      // «held» the count says the same in fewer words, and the longer one
      // was never measured there. The runs past the queue are counted
      // whole after it: the block's name is cut instead (task 150).
      end:
          (desk.taken == 0 &&
                  desk.waiting.isEmpty &&
                  desk.standing.isEmpty &&
                  !desk.held
              ? words.loadDeskFree(desk.free, desk.places)
              : (desk.extra > 0
                        ? words.loadDeskTakenExtra(
                            desk.taken,
                            desk.places,
                            desk.extra,
                          )
                        : words.loadDeskTaken(desk.taken, desk.places)) +
                    (desk.waiting.isEmpty
                        ? ''
                        : words.loadDeskWaiting(desk.waiting.length))) +
          (bypassing == 0 ? '' : words.loadDeskBypassing(bypassing)),
      hint: hints.isEmpty ? null : hints.join('\n'),
      action: _holdAction(context, words, desk),
    );
    return rows.isEmpty
        ? CompactBlock.body(
            title: words.blockLoadDesk,
            titleEnd: heading.end,
            titleEndHint: heading.hint,
            titleAction: heading.action,
            body: const SizedBox.shrink(),
          )
        : CompactBlock(
            title: words.blockLoadDesk,
            titleEnd: heading.end,
            titleEndHint: heading.hint,
            titleAction: heading.action,
            empty: '',
            rows: rows,
          );
  }

  /// Closes the open card once the frame is drawn, if its row is still not
  /// among the rows drawn: the panel's close is a `setState`, and one during
  /// this build would throw.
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

  /// The rows to draw, in order: holders by place, the runs that stand (task
  /// 152) in the order they came, the waiting by position,
  /// the places outside the queue, then the sessions' runs past it by reason,
  /// the heaviest first; each with the line it stands under. Built anew on
  /// every desk, under the pointer too: a run of a new reason stands under
  /// its own line at once.
  List<({LoadDeskRow row, _Group? group})> _shown(LoadDesk desk) {
    final holders = [...desk.holders]
      ..sort((a, b) => a.place.compareTo(b.place));
    final waiting = [...desk.waiting]
      ..sort((a, b) => a.position.compareTo(b.position));
    final bypassing = desk.outside.whereType<LoadSessionRun>().toList()
      ..sort((a, b) {
        final byWhy = a.why.index.compareTo(b.why.index);
        if (byWhy != 0) return byWhy;
        final byCores = b.cores.compareTo(a.cores);
        return byCores != 0 ? byCores : a.runKey.compareTo(b.runKey);
      });
    return [
      for (final holder in holders) (row: holder, group: null),
      for (final (index, run) in desk.standing.indexed)
        (row: run, group: index == 0 ? _Group.standing : null),
      // The idle class waits after every other run, under its own line
      // (task 152); the helper's positions already put it there.
      for (final (index, waiter) in waiting.indexed)
        (
          row: waiter,
          group: waiter.idle
              ? (index == 0 || !waiting[index - 1].idle ? _Group.idle : null)
              : (index == 0 ? _Group.waiting : null),
        ),
      for (final (index, row)
          in desk.outside.whereType<LoadTakenPlace>().indexed)
        (row: row, group: index == 0 ? _Group.outside : null),
      for (final (index, run) in bypassing.indexed)
        (
          row: run,
          group: index == 0 || bypassing[index - 1].why != run.why
              ? _groupOf(run.why)
              : null,
        ),
    ];
  }

  List<CompactEntry> _rows(
    BuildContext context,
    AppLocalizations words,
    LoadDesk desk,
    List<({LoadDeskRow row, _Group? group})> shown,
  ) {
    final theme = Theme.of(context);
    final drawn = {for (final entry in shown) entry.row.key};
    final problems = widget.problems;
    // Over the waiting; with none, over the first run that stands for a place
    // alone: that one is kept back too.
    final waits = shown.map((entry) => entry.row);
    final firstWaiting =
        waits.whereType<LoadWaiter>().firstOrNull ??
        waits
            .whereType<LoadStanding>()
            .where((run) => run.by.isEmpty && !run.stopping)
            .firstOrNull;
    return [
      if (!desk.files)
        CompactRow(
          key: const ValueKey('load-no-files'),
          label: words.loadDeskNoFiles,
          wraps: true,
          dimmed: true,
          mark: AgentMark(
            AgentSign.info,
            size: 12,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      if (problems[loadDeskHoldKey] case final said?)
        _problem(context, loadDeskHoldKey, said),
      // A run's sentence whose row the block does not draw: it ended.
      for (final MapEntry(:key, :value) in problems.entries)
        if (key != loadDeskHoldKey && !drawn.contains(loadRunKey(key)))
          _problem(context, key, value),
      for (final entry in shown) ...[
        if (desk.busy case final busy? when entry.row == firstWaiting)
          CompactRow(
            key: const ValueKey('load-busy-elsewhere'),
            label: loadBusyWords(words, busy),
            wraps: true,
            dimmed: true,
            startsGroup: entry.group != null,
            groupLabel: _groupLabel(words, entry.group),
            mark: AgentMark(
              AgentSign.info,
              size: 12,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        // The reason stands under the line of the row, and the row has none.
        _row(
          context,
          words,
          desk,
          entry.row,
          desk.busy != null && entry.row == firstWaiting ? null : entry.group,
        ),
        if (entry.row case LoadRun(:final token) when problems[token] != null)
          _problem(context, token, problems[token]!),
      ],
    ];
  }

  CompactRow _problem(BuildContext context, String key, String said) =>
      CompactRow(
        key: ValueKey('load-problem-$key'),
        label: said,
        failure: true,
        wraps: true,
        trailing: switch (widget.onDismissProblem) {
          final dismiss? => RowAction.sign(
            key: Key('load-problem-dismiss-$key'),
            sign: AgentMark(
              AgentSign.cross,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            tooltip: AppLocalizations.of(context)!.rowActionDismiss,
            act: const Act(OwnerAction.loadPress, what: ActOf.dismiss),
            onPressed: () => dismiss(key),
          ),
          null => null,
        },
      );

  String? _groupLabel(AppLocalizations words, _Group? group) => switch (group) {
    _Group.standing => words.loadDeskStandingGroup,
    _Group.waiting => words.loadDeskWaitingGroup,
    _Group.idle => words.loadDeskIdleGroup,
    _Group.outside => words.loadDeskOutsideGroup,
    _Group.noWrapper => words.loadRunGroup(words.loadRunWhyNoWrapper),
    _Group.sandbox => words.loadRunGroup(words.loadRunWhySandbox),
    _Group.notQueued => words.loadRunGroup(words.loadRunWhyNotQueued),
    null => null,
  };

  CompactRow _row(
    BuildContext context,
    AppLocalizations words,
    LoadDesk desk,
    LoadDeskRow row,
    _Group? group,
  ) {
    final groupLabel = _groupLabel(words, group);
    final key = row.key;
    final hover = widget.onHover == null
        ? null
        : (bool inside, Rect rect) => widget.onHover!(
            inside ? key : null,
            rect,
            inside ? (context) => _card(context, key) : null,
            inside ? _actions(key) : null,
          );
    return switch (row) {
      LoadRun() => _runRow(
        context,
        words,
        desk,
        row,
        groupLabel: groupLabel,
        onHover: hover,
      ),
      LoadTakenPlace(:final place, :final label) => CompactRow(
        key: ValueKey(key),
        mark: LoadPlaceMark(place, kind: LoadPlaceKind.outside),
        label: label ?? words.loadOutsideUnlabelled,
        dimmed: true,
        startsGroup: groupLabel != null,
        groupLabel: groupLabel,
        lit: widget.cardFor == key,
        onHover: hover,
      ),
      LoadSessionRun() => _bypassRow(
        context,
        words,
        desk,
        row,
        groupLabel: groupLabel,
        onHover: hover,
      ),
    };
  }

  /// A session's heavy run past the queue (task 150, R9): its sign, its
  /// session, what it runs and where, and on the right what it uses and how
  /// long it runs. No button: it is stopped where the session is.
  CompactRow _bypassRow(
    BuildContext context,
    AppLocalizations words,
    LoadDesk desk,
    LoadSessionRun run, {
    required String? groupLabel,
    required void Function(bool inside, Rect rect)? onHover,
  }) {
    final theme = Theme.of(context);
    final quiet = quieted(theme, theme.textTheme.bodySmall);
    final known = _sessionRowOf(run.session);
    final key = run.key;
    final (:project, :copy) = _whereOf(run.cwd);
    return CompactRow(
      key: ValueKey(key),
      mark: Tooltip(
        message: words.loadRunBypassHint,
        waitDuration: buttonTooltipWait,
        child: AgentMark(AgentSign.bypass, size: 12, color: quiet?.color),
      ),
      lead: _nameOf(words, run.session, run.sessionName),
      leadIsSession: true,
      leadColour: run.session == null && run.sessionName == null
          ? quiet?.color
          : sessionNameColour(context, run.session),
      nameMark: _programMark(theme, known),
      label: words.loadRunWhat(
        run.command.join(' '),
        copy == null ? project : words.loadRunWhere(project, copy),
      ),
      startsGroup: groupLabel != null,
      groupLabel: groupLabel,
      lit: widget.cardFor == key,
      onTap: _openSession(known),
      onHover: onHover,
      trailing: _uses(
        context,
        words,
        desk,
        run.cores,
        loadRowLength(words, clock.now().difference(run.since)),
        quiet,
      ),
    );
  }

  /// «1240% · 9 мин»: what a run's tree uses, in percents of one core as
  /// «Agents» says it, and how long it runs; the cores in words under the
  /// pointer.
  Widget _uses(
    BuildContext context,
    AppLocalizations words,
    LoadDesk desk,
    double cores,
    String length,
    TextStyle? style,
  ) {
    final said = Text(
      words.loadRunCores(formatCoreShare(cores), length),
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    final cpus = desk.cpus;
    return cpus == null
        ? said
        : Tooltip(
            message: words.loadRunCoresHint(loadCores(context, cores), cpus),
            waitDuration: buttonTooltipWait,
            child: said,
          );
  }

  CompactRow _runRow(
    BuildContext context,
    AppLocalizations words,
    LoadDesk desk,
    LoadRun run, {
    required String? groupLabel,
    required void Function(bool inside, Rect rect)? onHover,
  }) {
    final theme = Theme.of(context);
    final quiet = quieted(theme, theme.textTheme.bodySmall);
    final now = clock.now();
    final known = _sessionRow(run);
    final name = _name(words, run);
    // What the holder's tree uses, beside its time, when the helper measured
    // it (task 150, R8).
    final uses = switch (run) {
      LoadHolder(
        :final cores?,
        :final heldSince?,
        stopping: false,
        pausing: false,
      ) =>
        (cores: cores, length: loadRowLength(words, now.difference(heldSince))),
      _ => null,
    };
    final failing = quiet?.copyWith(color: theme.colorScheme.error);
    final (Widget mark, said, sayStyle) = switch (run) {
      LoadHolder(
        :final place,
        :final heldSince,
        :final stopping,
        :final pausing,
      ) =>
        (
          LoadPlaceMark(
            place,
            kind: stopping
                ? LoadPlaceKind.stopping
                : heldSince == null
                ? LoadPlaceKind.taking
                : LoadPlaceKind.running,
          ),
          stopping
              ? (run.yielding ? words.loadRunYielding : words.loadRunStopping)
              : pausing
              ? words.loadRunPausing
              : heldSince == null
              ? words.loadRunTaking
              : loadRowLength(words, now.difference(heldSince)),
          stopping ? failing : quiet,
        ),
      // No place, so no number: the sign of a pause stands for it.
      LoadStanding(:final by, :final stoodAt, :final stopping) => (
        Center(
          child: AgentMark(AgentSign.pause, size: 11, color: quiet?.color),
        ),
        stopping
            ? words.loadRunStopping
            : words.loadRunStands(
                loadPauseWord(words, by),
                loadRowLength(words, now.difference(stoodAt)),
              ),
        stopping ? failing : quiet,
      ),
      LoadWaiter(:final position, :final since) => (
        LoadPlaceMark(position, kind: LoadPlaceKind.queue),
        loadRowLength(words, now.difference(since)),
        quiet,
      ),
    };
    final key = run.key;
    final waitsForHold = run is LoadWaiter && desk.held && desk.free > 0;
    final button = _rowButton(context, words, run);
    final routine = run.routine;
    return CompactRow(
      key: ValueKey(key),
      mark: mark,
      lead: name,
      leadIsSession: true,
      leadColour: routine != null
          ? null
          : run.session == null && run.sessionName == null
          ? quiet?.color
          : sessionNameColour(context, run.session),
      // A periodic task's run: its alarm clock where a session's program
      // stands, its number for a name, its title before what it runs (task
      // 152).
      nameMark: routine != null
          ? AgentMark(
              // Its rule's kind, as the summary of its run says it (task 393).
              trackerRoutineSign(
                widget.tasks
                        .where(
                          (task) =>
                              task.project == routine.project &&
                              task.key == routine.key,
                        )
                        .firstOrNull
                        ?.kind ??
                    RoutineKind.periodic,
              ),
              size: 10,
              color: trackerRoutineColour(theme.brightness),
            )
          : _programMark(theme, known),
      // A waiting idle run stands under the line that says its class.
      // One that stands says why it does, and the tag would push its name out
      // of the narrow panel; a lowered one says that instead (task 152).
      tag: run is! LoadHolder
          ? null
          : _taskOf(run)?.lowered ?? false
          ? words.loadRunLoweredTag
          : run.idle
          ? words.loadRunIdleTag
          : run.extra
          ? words.loadRunExtraTag
          : null,
      label: routine != null
          ? '${routine.title} · ${_what(words, run)}'
          : _what(words, run),
      startsGroup: groupLabel != null,
      groupLabel: groupLabel,
      lit: widget.cardFor == key,
      onTap: routine != null ? _openTask(routine) : _openSession(known),
      onHover: onHover,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (waitsForHold) ...[
            Tooltip(
              key: Key('load-waits-for-hold-${run.token}'),
              message: words.loadRunWaitsForHold,
              waitDuration: buttonTooltipWait,
              child: SignBeside(
                style: quiet,
                child: AgentMark(
                  AgentSign.pause,
                  size: 9,
                  color: headingByTheOwner(theme.brightness),
                ),
              ),
            ),
            const SizedBox(width: 3),
          ],
          Flexible(
            child: switch (uses) {
              (:final cores, :final length) => _uses(
                context,
                words,
                desk,
                cores,
                length,
                sayStyle,
              ),
              null => Text(
                said,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: sayStyle,
              ),
            },
          ),
        ],
      ),
      trailingAction: button,
    );
  }

  /// The one button of a run's row: the pause of a run that can stand, the
  /// going on of one that does, the stop of any other that holds a place; the
  /// stop of the first two is on the card (task 152).
  Widget? _rowButton(
    BuildContext context,
    AppLocalizations words,
    LoadRun run,
  ) => switch (run) {
    LoadWaiter() => null,
    LoadHolder() || LoadStanding() =>
      _pauseButton(context, words, run, inCard: false) ??
          _stopButton(context, words, run, inCard: false),
  };

  /// The pause of a run that can stand, or the going on of one that something
  /// keeps; one that waits for a place alone has nothing to let go, and may be
  /// kept from going on. None for a run told to stop. At rest for one that
  /// waits.
  Widget? _pauseButton(
    BuildContext context,
    AppLocalizations words,
    LoadRun run, {
    required bool inCard,
  }) {
    final pause = widget.onPause;
    if (pause == null) return null;
    final bool paused;
    switch (run) {
      case LoadHolder(pausable: true, stopping: false, :final pausing):
        paused = pausing;
      case LoadStanding(stopping: false, :final by):
        paused = by.isNotEmpty;
      case LoadWaiter():
        paused = false;
      case _:
        return null;
    }
    if (run is! LoadWaiter && (widget.underWay?.call(run.token) ?? false)) {
      return inCard ? null : _turning(context, run.token);
    }
    final verb = paused ? 'go-on' : 'pause';
    return RowAction.sign(
      key: Key(
        inCard ? 'load-card-$verb-${run.token}' : 'load-$verb-${run.token}',
      ),
      sign: AgentMark(paused ? AgentSign.play : AgentSign.pause),
      tooltip: paused ? words.rowActionGoOnRun : words.rowActionPauseRun,
      act: Act(OwnerAction.loadPress, what: ActOf.pause, on: !paused),
      onPressed: run is LoadWaiter
          ? null
          : () => pause(run.token, paused: !paused),
    );
  }

  /// The stop of a run that holds a place or stands, or the turning of its
  /// press under way. At rest for one that waits.
  Widget? _stopButton(
    BuildContext context,
    AppLocalizations words,
    LoadRun run, {
    required bool inCard,
  }) {
    final stop = widget.onStop;
    if (stop == null) return null;
    if (run is! LoadWaiter && (widget.underWay?.call(run.token) ?? false)) {
      return inCard ? null : _turning(context, run.token);
    }
    final stopping = switch (run) {
      LoadHolder(:final stopping) || LoadStanding(:final stopping) => stopping,
      LoadWaiter() => false,
    };
    return RowAction.sign(
      key: Key(
        inCard ? 'load-card-stop-${run.token}' : 'load-stop-${run.token}',
      ),
      sign: AgentMark(
        AgentSign.power,
        color: Theme.of(context).colorScheme.error,
      ),
      tooltip: stopping ? words.rowActionKillRun : words.rowActionStopRun,
      act: Act(OwnerAction.loadPress, what: stopping ? ActOf.kill : ActOf.stop),
      onPressed: run is LoadWaiter ? null : () => stop(run, kill: stopping),
    );
  }

  /// The hold in the heading: «held» under its hint while the owner holds
  /// the queue, and the button that holds it or lets it go.
  Widget? _holdAction(
    BuildContext context,
    AppLocalizations words,
    LoadDesk desk,
  ) {
    final theme = Theme.of(context);
    final owner = headingByTheOwner(theme.brightness);
    // The heading's size, as the count beside it.
    final style = theme.textTheme.labelSmall?.copyWith(color: owner);
    final hold = widget.onHold;
    final busy = widget.underWay?.call(loadDeskHoldKey) ?? false;
    final Widget? button = hold == null
        ? null
        : busy
        ? SizedBox.fromSize(
            key: const Key('load-busy-hold'),
            size: BlockAction.size,
            child: Center(child: _spinner(theme)),
          )
        : BlockAction.sign(
            key: const Key('load-hold'),
            sign: AgentMark(
              desk.held ? AgentSign.play : AgentSign.pause,
              size: 12,
            ),
            tooltip: desk.held
                ? words.rowActionReleaseQueue
                : words.rowActionHoldQueue,
            act: Act(OwnerAction.loadPress, what: ActOf.hold, on: !desk.held),
            onPressed: () => hold(!desk.held),
          );
    if (!desk.held) return button;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Tooltip(
          message: words.loadDeskHeldHint,
          waitDuration: buttonTooltipWait,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SignBeside(
                style: style,
                child: AgentMark(AgentSign.pause, size: 10, color: owner),
              ),
              const SizedBox(width: 3),
              Text(words.loadDeskHeld, maxLines: 1, style: style),
            ],
          ),
        ),
        const SizedBox(width: 4),
        ?button,
      ],
    );
  }

  Widget _turning(BuildContext context, String key) => SizedBox(
    key: Key('load-busy-$key'),
    width: 22,
    height: rowActionHeight,
    child: Center(child: _spinner(Theme.of(context))),
  );

  Widget _spinner(ThemeData theme) => SizedBox(
    width: 10,
    height: 10,
    child: CircularProgressIndicator(
      strokeWidth: 1.5,
      color: quieted(theme, theme.textTheme.bodySmall)?.color,
    ),
  );

  /// The task whose run [run] is, while it is the run going on.
  RoutineTaskSummary? _taskOf(LoadRun run) => switch (run.routine) {
    LoadRunRoutine(:final project, :final key, run: final id?) =>
      widget.tasks
          .where(
            (task) =>
                task.project == project && task.key == key && task.run == id,
          )
          .firstOrNull,
    _ => null,
  };

  AgentSession? _sessionRow(LoadRun run) => _sessionRowOf(run.session);

  AgentSession? _sessionRowOf(String? session) => switch (session) {
    final id? => widget.sessionOf?.call(id),
    null => null,
  };

  /// The session's name as the window calls it: its row's, the helper's when
  /// the panel has no row, or that it is not known.
  String _name(AppLocalizations words, LoadRun run) => switch (run.routine) {
    final routine? => '@${routine.key}',
    null => _nameOf(words, run.session, run.sessionName),
  };

  String _nameOf(AppLocalizations words, String? session, String? named) =>
      switch (_sessionRowOf(session)) {
        final row? => panelLabel(row),
        null => named ?? words.loadRunUnknownSession,
      };

  /// The sign of the session's program beside its name, when the panel has
  /// its row.
  Widget? _programMark(ThemeData theme, AgentSession? known) => switch (known) {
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
  };

  /// A press on a periodic run's row opens its task's tab.
  VoidCallback? _openTask(LoadRunRoutine routine) =>
      switch (widget.onOpenTask) {
        final open? => () => open(
          routine.project,
          TrackerRoutineKey(routine.key),
        ),
        null => null,
      };

  /// A press on a run's row is a press on its session's row.
  VoidCallback? _openSession(AgentSession? known) =>
      switch ((known, widget.link)) {
        (final row?, final link?) => acted(
          Act(OwnerAction.sessionOpen, session: row),
          () => link.open(row.id),
        ),
        _ => null,
      };

  /// «label · command · project · copy»: the command only when it is not the
  /// label, which it is for a run started without one.
  String _what(AppLocalizations words, LoadRun run) {
    final command = run.command.join(' ');
    final what = command == run.label ? run.label : '${run.label} · $command';
    final (:project, :copy) = _whereOf(run.cwd);
    return words.loadRunWhat(
      what,
      copy == null ? project : words.loadRunWhere(project, copy),
    );
  }

  /// The project of [cwd] by git, whichever worktree or subfolder of it the
  /// run was started in, and the worktree's name when it is not the main
  /// checkout.
  ({String project, String? copy}) _whereOf(String cwd) => _where.putIfAbsent(
    cwd,
    () {
      final project = projectOf(cwd);
      final checkout = checkoutOf(
        cwd,
        exists: (path) =>
            FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound,
      );
      return (
        project: _base(project),
        copy: checkout == null || checkout == project ? null : _base(checkout),
      );
    },
  );

  static String _base(String path) {
    final trimmed = path.endsWith('/') && path.length > 1
        ? path.substring(0, path.length - 1)
        : path;
    return trimmed.substring(trimmed.lastIndexOf('/') + 1);
  }

  /// The row of [key] as the newest desk has it, wherever it stands there,
  /// and null once the desk no longer has it: its card then draws nothing and
  /// closes ([LoadDeskBlock.onCloseCard]).
  LoadDeskRow? _rowOf(String key) {
    final desk = widget.desk;
    final rows = <LoadDeskRow>[
      ...?desk?.holders,
      ...?desk?.standing,
      ...?desk?.waiting,
      ...?desk?.outside,
    ];
    return rows.where((row) => row.key == key).firstOrNull;
  }

  Widget _card(BuildContext context, String key) {
    final words = AppLocalizations.of(context)!;
    final row = _rowOf(key);
    final desk = widget.desk;
    if (row == null || desk == null) return const SizedBox.shrink();
    final task = row is LoadRun ? _taskOf(row) : null;
    return LoadRunHoverCard(
      row: row,
      places: desk.places,
      cpus: desk.cpus,
      waitsForHold: desk.held && desk.free > 0,
      busy: switch (desk.busy) {
        final busy? => loadBusyWords(words, busy),
        null => null,
      },
      lowered: task?.lowered ?? false,
      awayReturn: task?.onReturn ?? widget.awayReturn,
      who: switch (row) {
        LoadRun() => _name(words, row),
        LoadSessionRun(:final session, :final sessionName) => _nameOf(
          words,
          session,
          sessionName,
        ),
        LoadTakenPlace() => null,
      },
      session: switch (row) {
        LoadRun() => _sessionRow(row)?.id,
        LoadSessionRun(:final session) => _sessionRowOf(session)?.id,
        LoadTakenPlace() => null,
      },
      link: widget.link,
      home: widget.home,
      now: clock.now(),
    );
  }

  /// The buttons along the card's edge, read as the card builds by the row's
  /// key: the desk moves while it is open, and a stop pressed there stops this
  /// run, wherever it stands now, and none once it is gone. Those of the run
  /// as the card opened stand first, at rest once they are not for it.
  RowCardActions _actions(String key) => RowCardActions((context) {
    final opened = _cardOpened?.key == key ? _cardOpened : null;
    final row = _rowOf(key);
    if (row is! LoadRun) return const [];
    final words = AppLocalizations.of(context)!;
    List<Widget> own() => [
      ?_pauseButton(context, words, row, inCard: true),
      ?_stopButton(context, words, row, inCard: true),
    ];
    return switch (row) {
      LoadWaiter() => switch (_moveButtons(context, row)) {
        [] => const [],
        final moves => [
          if (opened is LoadHolder || opened is LoadStanding) ...own(),
          ...moves,
        ],
      },
      LoadHolder() || LoadStanding() => [
        if (opened is LoadWaiter) ..._moveButtons(context, row),
        ...own(),
      ],
    };
  });

  /// The two buttons that move [run] in the queue: always both, each at its
  /// place, the one with nobody to change places with at rest. None from a
  /// helper that takes no order.
  List<Widget> _moveButtons(BuildContext context, LoadRun run) {
    final desk = widget.desk;
    final move = widget.onMove;
    if (desk == null || desk.orders == null || move == null) return const [];
    final words = AppLocalizations.of(context)!;
    return [
      for (final (way, up) in [('up', true), ('down', false)])
        RowAction.sign(
          key: Key('load-$way-${run.token}'),
          sign: AgentMark(up ? AgentSign.up : AgentSign.down),
          tooltip: up ? words.rowActionRunUp : words.rowActionRunDown,
          act: Act(OwnerAction.loadPress, what: up ? ActOf.up : ActOf.down),
          onPressed: desk.neighbour(run.token, up: up) == null
              ? null
              : () => move(run.token, up: up),
        ),
    ];
  }
}
