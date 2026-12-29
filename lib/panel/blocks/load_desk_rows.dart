import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/action_log.dart';
import '../../app/formatting.dart';
import '../../core/model/agent_session.dart';
import '../../core/model/load_desk.dart';
import '../../core/model/load_pause.dart';
import '../../core/model/routine_task.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/sign_beside.dart';
import '../../shared/window_measure.dart';
import '../../tracker/tracker_model.dart' show TrackerRef, TrackerRoutineKey;
import '../../tracker/tracker_row_parts.dart'
    show trackerRoutineColour, trackerRoutineSign;
import '../compact_block.dart';
import '../hover_card.dart';
import 'agent_marks.dart';
import 'agents_block.dart' show markMoving, panelLabel;
import 'load_desk_block.dart';
import 'run_place.dart';
import 'session_sections.dart' show sessionNameColour;
import 'vendor_mark.dart';

/// What the keys of the rows and cards of the projects' queues begin with, so
/// that no other block takes them for its own.
const queueKeyPrefix = 'queue:';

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
        width: WindowMeasure.of(context)(13),
        height: WindowMeasure.of(context)(13),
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

/// What the rows, the cards and the buttons of one load desk are drawn from:
/// the heavy runs' ([LoadDeskBlock]) or, with [queue], a project's queue's
/// (`QueuesBlock`), which holds commands of any kind and not runs.
@immutable
class LoadDeskView {
  const LoadDeskView({
    required this.desk,
    this.queue,
    this.ofBranch = false,
    this.tint,
    this.problems = const {},
    this.underWay,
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
  });

  /// See [LoadDeskBlock.desk].
  final LoadDesk desk;

  /// The queue whose desk it is, by [ProjectQueue.id]; null for the runs'.
  final String? queue;

  /// Whether that is a branch's queue ([ProjectQueue.branch]): its rows are
  /// named by the branches landed, and where they stand is on the card.
  final bool ofBranch;

  /// The colour of the section the rows stand in ([CompactRow.tint]).
  final Color? tint;
  final Map<String, String> problems;
  final bool Function(String key)? underWay;
  final AgentSession? Function(String id)? sessionOf;
  final SessionRowLink? link;
  final String home;
  final void Function(bool held)? onHold;
  final void Function(LoadRun run, {required bool kill})? onStop;
  final void Function(String token, {required bool paused})? onPause;
  final void Function(String token, {required bool up})? onMove;
  final List<RoutineTaskSummary> tasks;
  final AwayReturn awayReturn;
  final void Function(String project, TrackerRef routine)? onOpenTask;
  final void Function(String key)? onDismissProblem;
  final void Function(
    String? key,
    Rect row,
    WidgetBuilder? card,
    RowCardActions? actions,
  )?
  onHover;

  /// The key of the row whose card is open ([LoadDeskRows.keyOf]).
  final String? cardFor;
}

/// The rows of one load desk, their cards and buttons, for the blocks that
/// draw desks. It outlives a build: a card reads the newest [view] by its
/// row's key, wherever the row stands there.
class LoadDeskRows {
  LoadDeskRows(this._view);

  LoadDeskView get view => _view;
  LoadDeskView _view;
  set view(LoadDeskView view) {
    final opened = _view.cardFor != view.cardFor;
    _view = view;
    if (!opened) return;
    _cardOpened = switch (view.cardFor) {
      final key? => _rowOf(key),
      null => null,
    };
  }

  /// The run of the open card as the card opened: the buttons it had then
  /// stand first and keep their places till the card closes, whatever became
  /// of the run, so that no other button comes under a pointer that is on one
  /// of them (task 526).
  LoadDeskRow? _cardOpened;

  /// The project and the checkout of each folder runs were started in.
  final _places = RunPlaces();

  /// What the keys of a queue's rows begin with: the tokens are the
  /// machine's, but the numbers of the places are each desk's own.
  String get _prefix => switch (view.queue) {
    final queue? => '$queueKeyPrefix$queue\u0000',
    null => '',
  };

  /// The key of [row] in its block, and of its card.
  String keyOf(LoadDeskRow row) => '$_prefix${row.key}';

  /// The keys of the rows [entries] draws.
  Set<String> get keys => {for (final entry in _shown) keyOf(entry.row)};

  /// The rows to draw, and what the presses on them could not do.
  List<CompactEntry> entries(BuildContext context) =>
      _rows(context, AppLocalizations.of(context)!, view.desk, _shown);

  /// The rows to draw, in order: holders by place, the runs that stand (task
  /// 152) in the order they came, the waiting by position,
  /// the places outside the queue, then the sessions' runs past it by reason,
  /// the heaviest first; each with the line it stands under. Built anew on
  /// every desk, under the pointer too: a run of a new reason stands under
  /// its own line at once.
  List<({LoadDeskRow row, _Group? group})> get _shown {
    final desk = view.desk;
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
    final commands = view.queue != null;
    final problems = view.problems;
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
          key: ValueKey('${_prefix}load-no-files'),
          label: commands ? words.queueNoFiles : words.loadDeskNoFiles,
          wraps: true,
          dimmed: true,
          tint: view.tint,
          mark: AgentMark(
            AgentSign.info,
            size: 12,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ?holdProblem(context),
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
            tint: view.tint,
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

  /// What the owner's hold could not do; the button is on the heading, and so
  /// this is in sight while the rows are folded away.
  CompactRow? holdProblem(BuildContext context) =>
      switch (view.problems[loadDeskHoldKey]) {
        final said? => _problem(context, loadDeskHoldKey, said),
        null => null,
      };

  CompactRow _problem(BuildContext context, String key, String said) =>
      CompactRow(
        key: ValueKey('${_prefix}load-problem-$key'),
        label: said,
        failure: true,
        wraps: true,
        trailing: switch (view.onDismissProblem) {
          final dismiss? => RowAction.sign(
            key: Key('${_prefix}load-problem-dismiss-$key'),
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
    final key = keyOf(row);
    final hover = view.onHover == null
        ? null
        : (bool inside, Rect rect) => view.onHover!(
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
        tint: view.tint,
        startsGroup: groupLabel != null,
        groupLabel: groupLabel,
        lit: view.cardFor == key,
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
    final quiet = quietIn(theme, theme.textTheme.bodySmall, view.tint);
    final known = _sessionRowOf(run.session);
    final key = keyOf(run);
    final (:project, :copy) = _places.of(run.cwd);
    return CompactRow(
      key: ValueKey(key),
      mark: Tooltip(
        message: words.loadRunBypassHint,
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
      tint: view.tint,
      startsGroup: groupLabel != null,
      groupLabel: groupLabel,
      lit: view.cardFor == key,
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
    final quiet = quietIn(theme, theme.textTheme.bodySmall, view.tint);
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
    final key = keyOf(run);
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
                view.tasks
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
      tint: view.tint,
      startsGroup: groupLabel != null,
      groupLabel: groupLabel,
      lit: view.cardFor == key,
      onTap: routine != null ? _openTask(routine) : _openSession(known),
      onHover: onHover,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (waitsForHold) ...[
            Tooltip(
              key: Key('load-waits-for-hold-${run.token}'),
              message: words.loadRunWaitsForHold,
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

  /// The presses on [run] as its card has them, for a card of another block.
  List<Widget> cardPresses(BuildContext context, LoadRun run) {
    final words = AppLocalizations.of(context)!;
    return [
      ?_pauseButton(context, words, run, inCard: true),
      ?_stopButton(context, words, run, inCard: true),
    ];
  }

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
    final pause = view.onPause;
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
    if (run is! LoadWaiter && (view.underWay?.call(run.token) ?? false)) {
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
    final stop = view.onStop;
    if (stop == null) return null;
    if (run is! LoadWaiter && (view.underWay?.call(run.token) ?? false)) {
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
      tooltip: switch (view.queue) {
        null => stopping ? words.rowActionKillRun : words.rowActionStopRun,
        _ => stopping ? words.queueKillCommand : words.queueStopCommand,
      },
      act: Act(OwnerAction.loadPress, what: stopping ? ActOf.kill : ActOf.stop),
      onPressed: run is LoadWaiter ? null : () => stop(run, kill: stopping),
    );
  }

  /// The side of the sign of a pause in [heldSign].
  static const double heldSignSide = 10;

  /// «held» under its hint, for a heading; null while the desk is not. [short]
  /// is the sign of a pause alone, for a heading with no room for the word.
  Widget? heldSign(BuildContext context, {bool short = false}) {
    if (!view.desk.held) return null;
    final words = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final owner = headingByTheOwner(theme.brightness);
    // The heading's size, as the count beside it.
    final style = theme.textTheme.labelSmall?.copyWith(color: owner);
    return Tooltip(
      message: view.queue == null
          ? words.loadDeskHeldHint
          : words.queueHeldHint,
      child: short
          ? AgentMark(AgentSign.pause, size: heldSignSide, color: owner)
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // A queue's heading is short of room, and the word says it all.
                if (view.queue == null) ...[
                  SignBeside(
                    style: style,
                    child: AgentMark(
                      AgentSign.pause,
                      size: heldSignSide,
                      color: owner,
                    ),
                  ),
                  const SizedBox(width: 3),
                ],
                Text(words.loadDeskHeld, maxLines: 1, style: style),
              ],
            ),
    );
  }

  /// The heading's button that holds the queue or lets it go, or the turning
  /// of its press under way. [of] tells it from the same one of another block.
  Widget? holdButton(
    BuildContext context, {
    String of = '',
  }) => switch (_hold(context)) {
    null => null,
    (underWay: true, act: _, sign: _, tooltip: _, onPressed: _) =>
      SizedBox.fromSize(
        key: Key('$of${_prefix}load-busy-hold'),
        size: Size(
          WindowMeasure.of(context)(BlockAction.size.width),
          WindowMeasure.of(context)(BlockAction.size.height),
        ),
        child: Center(child: _spinner(context)),
      ),
    final hold => BlockAction.sign(
      key: Key('$of${_prefix}load-hold'),
      sign: AgentMark(hold.sign, size: 12),
      tooltip: hold.tooltip,
      act: hold.act,
      onPressed: hold.onPressed,
    ),
  };

  /// The same button on a queue's card, at rest while its press is under way.
  Widget? holdCardButton(BuildContext context) => switch (_hold(context)) {
    null => null,
    final hold => RowAction.sign(
      key: Key('${_prefix}load-card-hold'),
      sign: AgentMark(hold.sign),
      tooltip: hold.tooltip,
      act: hold.act,
      onPressed: hold.underWay ? null : hold.onPressed,
    ),
  };

  ({
    bool underWay,
    AgentSign sign,
    String tooltip,
    Act act,
    VoidCallback onPressed,
  })?
  _hold(BuildContext context) {
    final hold = view.onHold;
    if (hold == null) return null;
    final words = AppLocalizations.of(context)!;
    final held = view.desk.held;
    return (
      underWay: view.underWay?.call(loadDeskHoldKey) ?? false,
      sign: held ? AgentSign.play : AgentSign.pause,
      tooltip: switch (view.queue) {
        null => held ? words.rowActionReleaseQueue : words.rowActionHoldQueue,
        _ => held ? words.queueRelease : words.queueHold,
      },
      act: Act(OwnerAction.loadPress, what: ActOf.hold, on: !held),
      onPressed: () => hold(!held),
    );
  }

  Widget _turning(BuildContext context, String key) => SizedBox(
    key: Key('load-busy-$key'),
    width: WindowMeasure.of(context)(22),
    height: WindowMeasure.of(context)(rowActionHeight),
    child: Center(child: _spinner(context)),
  );

  Widget _spinner(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox.square(
      dimension: WindowMeasure.of(context)(10),
      child: CircularProgressIndicator(
        strokeWidth: 1.5,
        color: quietIn(theme, theme.textTheme.bodySmall, view.tint)?.color,
      ),
    );
  }

  /// The task whose run [run] is, while it is the run going on.
  RoutineTaskSummary? _taskOf(LoadRun run) => switch (run.routine) {
    LoadRunRoutine(:final project, :final key, run: final id?) =>
      view.tasks
          .where(
            (task) =>
                task.project == project && task.key == key && task.run == id,
          )
          .firstOrNull,
    _ => null,
  };

  AgentSession? _sessionRow(LoadRun run) => _sessionRowOf(run.session);

  AgentSession? _sessionRowOf(String? session) => switch (session) {
    final id? => view.sessionOf?.call(id),
    null => null,
  };

  /// The session's name as the window calls it: its row's, the helper's when
  /// the panel has no row, or that it is not known.
  String _name(AppLocalizations words, LoadRun run) => switch (run.routine) {
    final routine? => '@${routine.key}',
    null when _outsideSessions(run) =>
      run.foreign ? words.queueForeignSession : words.queueTerminal,
    null => _nameOf(words, run.session, run.sessionName),
  };

  /// Whether a queue's command is of no session the helper names: one started
  /// in a terminal, or by a session that is not the owner's.
  bool _outsideSessions(LoadRun run) =>
      view.queue != null && run.session == null && run.sessionName == null;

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
  VoidCallback? _openTask(LoadRunRoutine routine) => switch (view.onOpenTask) {
    final open? => () => open(routine.project, TrackerRoutineKey(routine.key)),
    null => null,
  };

  /// A press on a run's row is a press on its session's row.
  VoidCallback? _openSession(AgentSession? known) =>
      switch ((known, view.link)) {
        (final row?, final link?) => acted(
          Act(OwnerAction.sessionOpen, session: row),
          () => link.open(row.id),
        ),
        _ => null,
      };

  /// «label · command · project · copy»: the command only when it is not the
  /// label, which it is for a run started without one. A queue's row leaves
  /// the command to its card: there the label says what stands (task 544).
  String _what(AppLocalizations words, LoadRun run) {
    if (view.ofBranch) return run.label;
    final command = run.command.join(' ');
    final what = view.queue != null || command == run.label
        ? run.label
        : '${run.label} · $command';
    final (:project, :copy) = _places.of(run.cwd);
    return words.loadRunWhat(
      what,
      copy == null ? project : words.loadRunWhere(project, copy),
    );
  }

  /// The row of [key] as the newest desk has it, wherever it stands there,
  /// and null once the desk no longer has it: its card then draws nothing and
  /// closes ([LoadDeskBlock.onCloseCard]).
  LoadDeskRow? _rowOf(String key) {
    final desk = view.desk;
    final rows = <LoadDeskRow>[
      ...desk.holders,
      ...desk.standing,
      ...desk.waiting,
      ...desk.outside,
    ];
    return rows.where((row) => keyOf(row) == key).firstOrNull;
  }

  Widget _card(BuildContext context, String key) {
    final words = AppLocalizations.of(context)!;
    final row = _rowOf(key);
    final desk = view.desk;
    if (row == null) return const SizedBox.shrink();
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
      awayReturn: task?.onReturn ?? view.awayReturn,
      who: switch (row) {
        LoadRun() when _outsideSessions(row) => null,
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
      ofQueue: view.queue != null,
      link: view.link,
      home: view.home,
      now: clock.now(),
    );
  }

  /// The buttons along the card's edge, read as the card builds by the row's
  /// key: the desk moves while it is open, and a stop pressed there stops this
  /// run, wherever it stands now, and none once it is gone. Those of the run
  /// as the card opened stand first, at rest once they are not for it.
  RowCardActions _actions(String key) => RowCardActions((context) {
    final opened = _openedAs(key);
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

  LoadDeskRow? _openedAs(String key) => switch (_cardOpened) {
    final row? when keyOf(row) == key => row,
    _ => null,
  };

  /// The two buttons that move [run] in the queue: always both, each at its
  /// place, the one with nobody to change places with at rest. None from a
  /// helper that takes no order.
  List<Widget> _moveButtons(BuildContext context, LoadRun run) {
    final desk = view.desk;
    final move = view.onMove;
    if (desk.orders == null || move == null) return const [];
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
