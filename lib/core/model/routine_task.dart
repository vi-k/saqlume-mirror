/// A periodic task of the tracker (task 84): a task that is never done but
/// runs again at its time, by a command, an agent's session or both. The
/// helper keeps the schedule; the window draws what the helper says of it.
library;

import 'package:flutter/foundation.dart' show listEquals, mapEquals;

import 'load_pause.dart';
import 'routine_event.dart';
import 'window_values.dart';

/// Where a periodic task stands, as its header says it.
enum RoutineStatus {
  open,
  paused,

  /// The condition it waited for came: it runs no more until the owner
  /// says.
  stopped,
  done,
  dropped;

  static RoutineStatus? fromWire(Object? value) => switch (value) {
    'open' => open,
    'paused' => paused,
    'stopped' => stopped,
    'done' => done,
    'dropped' => dropped,
    _ => null,
  };

  String get wire => name;

  bool get isClosed => this == done || this == dropped;
}

/// Who does a run.
enum RoutineRunner {
  command,
  agent,

  /// A command, then an agent's session with what it printed.
  commandThenAgent;

  static RoutineRunner? fromWire(Object? value) => switch (value) {
    'command' => command,
    'agent' => agent,
    'command_then_agent' => commandThenAgent,
    _ => null,
  };

  String get wire => switch (this) {
    command => 'command',
    agent => 'agent',
    commandThenAgent => 'command_then_agent',
  };

  bool get hasCommand => this != agent;
  bool get hasAgent => this != command;
}

/// What starts a routine, as its rule says: its block, its sign and its words
/// are by it (task 522).
enum RoutineKind {
  /// The owner's press, a session or a script: `manual`.
  manual,

  /// Its moment, once: `once 2026-12-20 09:00` (task 393).
  once,

  /// Something that happened: `on low_power_mode:began` (task 383).
  event,

  /// Its rule, again and again; a rule this build cannot read among them.
  periodic;

  static RoutineKind of(String? rule) {
    final text = rule?.trim() ?? '';
    if (text == routineManualRule) return manual;
    if (text.startsWith('once ')) return once;
    return text.startsWith('on ') ? event : periodic;
  }
}

/// The rule of a routine that runs only when started (task 522).
const routineManualRule = 'manual';

/// Where the command of a routine run by hand goes (task 522).
enum RoutinePlace {
  /// By the helper, unseen: no `place` in its header.
  background,

  /// The lower terminal of the project's Conversation in the centre.
  bottom,

  /// A terminal of the window's of its own.
  terminal;

  /// In the background for a place this build does not know: the helper runs
  /// such a command there, once allowed.
  static RoutinePlace fromWire(Object? value) => switch (value) {
    'bottom' => bottom,
    'terminal' => terminal,
    _ => background,
  };

  /// The header's word; none for the background.
  String? get wire => this == background ? null : name;

  bool get inTerminal => this != background;
}

/// The phase of a run going on.
enum RoutinePhase {
  command,

  /// It waits for the window to start its session.
  waiting,

  /// The window was asked to start its session; none took it yet.
  launching,
  agent,

  /// Its time came, and it waits for the owner to be away (task 152): no
  /// run has begun.
  away;

  static RoutinePhase? fromWire(Object? value) => switch (value) {
    'command' => command,
    'waiting' => waiting,
    'launching' => launching,
    'agent' => agent,
    'away' => away,
    _ => null,
  };
}

/// How a run ended.
enum RoutineOutcome {
  nothing,
  found,
  stopped,
  failed,

  /// Times that passed with no run: the Mac slept, the helper was down or
  /// the run waited for the window.
  missed;

  static RoutineOutcome? fromWire(Object? value) => switch (value) {
    'nothing' => nothing,
    'found' => found,
    'stopped' => stopped,
    'failed' => failed,
    'missed' => missed,
    _ => null,
  };

  /// Whether an end of this kind is announced with a banner.
  bool get announced => this == found || this == stopped || this == failed;
}

/// What started a run.
enum RoutineTrigger {
  schedule,
  owner,
  trigger,
  catchUp,

  /// Something that happened (task 383).
  event;

  static RoutineTrigger fromWire(Object? value) => switch (value) {
    'owner' => owner,
    'trigger' => trigger,
    'catch_up' => catchUp,
    'event' => event,
    _ => schedule,
  };
}

/// Why a routine on events was paused: each run brought on the next (task
/// 383), as its history's line writes it.
const routineEventLoop = 'event loop';

/// A line of a periodic task's history (`runs.jsonl`): one run's end, or
/// the times missed.
final class RoutineRunLine {
  const RoutineRunLine({
    required this.id,
    required this.started,
    required this.ended,
    required this.outcome,
    this.by = RoutineTrigger.schedule,
    this.report = '',
    this.why,
    this.log,
    this.logPath,
    this.session,
    this.next,
    this.nextReason,
    this.announced = false,
    this.interrupted,
    this.inTerminal = false,
    this.events = const [],
    this.eventsMore = 0,
  });

  /// One the helper wrote, or null for a line this build cannot read.
  static RoutineRunLine? tryFromJson(Object? json) {
    if (json case {
      'id': final String id,
      'started': final String started,
      'ended': final String ended,
      'outcome': final outcomeName,
    }) {
      final outcome = RoutineOutcome.fromWire(outcomeName);
      final from = DateTime.tryParse(started);
      final to = DateTime.tryParse(ended);
      if (outcome == null || from == null || to == null) return null;
      String? text(String key) => switch (json[key]) {
        final String value when value.isNotEmpty => value,
        _ => null,
      };
      return RoutineRunLine(
        id: id,
        started: from,
        ended: to,
        outcome: outcome,
        by: RoutineTrigger.fromWire(json['by']),
        report: json['report'] as String? ?? '',
        why: text('why'),
        log: text('log'),
        logPath: text('log_path'),
        session: text('session'),
        next: switch (text('next')) {
          final String value => DateTime.tryParse(value),
          null => null,
        },
        nextReason: text('next_reason'),
        announced: json['announced'] == true,
        interrupted: (json['interrupted'] as num?)?.toInt(),
        inTerminal: json['place'] == 'terminal',
        events: [
          if (json['events'] case final List<Object?> events)
            for (final event in events) ?RoutineRunEvent.tryFromJson(event),
        ],
        eventsMore: (json['events_more'] as num?)?.toInt() ?? 0,
      );
    }
    return null;
  }

  /// `<key>-<n>`, `<task>-<n>` for a run before task 426: the count of the
  /// run after its routine.
  final String id;
  final DateTime started;
  final DateTime ended;
  final RoutineOutcome outcome;
  final RoutineTrigger by;

  /// One line: what the run found, or why it failed.
  final String report;

  /// Why it failed or was missed: `timeout`, `exit 3`, `asleep`.
  final String? why;

  /// The run whose log the helper keeps, by its id; none without one.
  final String? log;

  /// Where that log is, as a task's tab is told; none for a log gone, and
  /// in the snapshot's summary.
  final String? logPath;

  /// The session that did it, as the tracker writes it.
  final String? session;

  /// The time of the next run the session asked for instead of the rule's.
  final DateTime? next;
  final String? nextReason;

  /// Whether the window has announced it.
  final bool announced;

  /// How many runs in a row were interrupted, this one the last (task 152):
  /// the owner came back, another run needed the place, the Mac went on
  /// battery or got hot.
  final int? interrupted;

  /// Its command ran in a terminal, which kept what it printed: no log
  /// (task 522).
  final bool inTerminal;

  /// What happened that the run was told of, the first first, and how many
  /// more the line has no room for (task 383).
  final List<RoutineRunEvent> events;
  final int eventsMore;

  /// All it says: every snapshot reads it anew, and the same line is equal.
  List<Object?> get _said => [
    id,
    started,
    ended,
    outcome,
    by,
    report,
    why,
    log,
    logPath,
    session,
    next,
    nextReason,
    announced,
    interrupted,
    inTerminal,
    Object.hashAll(events),
    eventsMore,
  ];

  @override
  bool operator ==(Object other) =>
      other is RoutineRunLine &&
      listEquals(other._said, _said) &&
      listEquals(other.events, events);

  @override
  int get hashCode => Object.hashAll(_said);
}

/// A periodic task's `login` for the shared login of Claude Code, chosen
/// as such: a header with none takes the one a new session in its project
/// is offered first.
const routineSharedLogin = 'shared';

/// A periodic task's header as the tracker's list carries it: the row and
/// the tab draw it.
final class TrackerRoutine {
  const TrackerRoutine({
    required this.status,
    required this.runner,
    this.rule,
    this.zone,
    this.next,
    this.nextReason,
    this.command,
    this.agent,
    this.login,
    this.model,
    this.limit = 0,
    this.run,
    this.phase,
    this.runStarted,
    this.phaseStarted,
    this.runs = 0,
    this.editOpen,
    this.when,
    this.due,
    this.onReturn,
    this.place = RoutinePlace.background,
  });

  /// None for a header this build cannot read.
  static TrackerRoutine? tryFromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final status = RoutineStatus.fromWire(json['status']);
    final runner = RoutineRunner.fromWire(json['runner']);
    if (status == null || runner == null) return null;
    String? text(String key) => switch (json[key]) {
      final String value when value.isNotEmpty => value,
      _ => null,
    };
    DateTime? moment(String key) => switch (text(key)) {
      final String value => DateTime.tryParse(value),
      null => null,
    };
    return TrackerRoutine(
      status: status,
      runner: runner,
      rule: text('rule'),
      zone: text('zone'),
      next: moment('next'),
      nextReason: text('next_reason'),
      command: text('command'),
      agent: text('agent'),
      login: text('login'),
      model: text('model'),
      limit: (json['limit'] as num?)?.toInt() ?? 0,
      run: text('run'),
      phase: RoutinePhase.fromWire(json['phase']),
      runStarted: moment('run_started'),
      phaseStarted: moment('phase_started'),
      runs: (json['runs'] as num?)?.toInt() ?? 0,
      when: text('when'),
      due: moment('due'),
      onReturn: AwayReturn.fromWire(json['on_return']),
      place: RoutinePlace.fromWire(json['place']),
      editOpen: switch (json['edit_open']) {
        {'number': final num number} && final Map<String, Object?> open => (
          number: number.toInt(),
          session: switch (open['session']) {
            final String session when session.isNotEmpty => session,
            _ => null,
          },
          reason: open['title'] as String? ?? '',
        ),
        _ => null,
      },
    );
  }

  final RoutineStatus status;
  final RoutineRunner runner;

  /// `every 30m`, `at 09:00 daily`, `at 10:00 mon,wed`,
  /// `at 10:00 monthly 15`, `once 2026-12-20 09:00`, `manual`; none for a
  /// header without one, which runs only when asked.
  final String? rule;
  final String? zone;

  /// What starts it, by its rule.
  RoutineKind get kind => RoutineKind.of(rule);

  /// Its rule runs once (task 393).
  bool get once => kind == RoutineKind.once;

  /// The next run's time; none when there is none.
  final DateTime? next;
  final String? nextReason;
  final String? command;

  /// `claude` or `codex`.
  final String? agent;

  /// The folder of Claude Code's login a run's session starts under,
  /// [routineSharedLogin] for the shared one; none for the one a new
  /// session in the project is offered first.
  final String? login;
  final String? model;

  /// The limit of a run, seconds.
  final int limit;

  /// The run going on, by its id; none when none.
  final String? run;
  final RoutinePhase? phase;
  final DateTime? runStarted;
  final DateTime? phaseStarted;

  /// How many runs it has had.
  final int runs;

  /// The edit a session proposed that waits for the owner (task 334): its
  /// number, the session that proposed it (`claude <id>`) and its reason.
  final RoutineEditOpen? editOpen;

  /// The condition over the rule (task 152): `away` runs it only while
  /// the owner is not at the Mac; none for none.
  final String? when;

  /// It runs only while the owner is away.
  bool get whenAway => when == 'away';

  /// When the run waiting for the owner to be away fell due.
  final DateTime? due;

  /// What its run does once the owner is back; none as the settings say.
  final AwayReturn? onReturn;

  /// Where its header says its command goes (task 522).
  final RoutinePlace place;

  /// Its command runs in a terminal: only one run by hand, by a command
  /// alone, does.
  bool get inTerminal =>
      kind == RoutineKind.manual &&
      runner == RoutineRunner.command &&
      place.inTerminal;
}

/// A periodic task's edit waiting for the owner, as the list carries it.
typedef RoutineEditOpen = ({int number, String? session, String reason});

/// What the helper's snapshot says of one periodic task of any project:
/// the window's block, banners and overdue mark read it, not the tracker,
/// for a task may live in a folder the window does not watch.
final class RoutineTaskSummary {
  const RoutineTaskSummary({
    required this.project,
    required this.key,
    required this.title,
    required this.status,
    required this.runner,
    this.rule,
    this.next,
    this.nextReason,
    this.phase,
    this.last,
    this.unannounced,
    this.unannouncedOthers = 0,
    this.unannouncedThrough,
    this.session,
    this.commandChanged = false,
    this.editsOpen = 0,
    this.when,
    this.due,
    this.onReturn,
    this.run,
    this.paused,
    this.pausable = false,
    this.lowered = false,
    this.asks = false,
    this.once = false,
    this.manual = false,
    this.inTerminal = false,
    this.deaf = const {},
    this.notWritten,
  });

  /// One the helper wrote, or null for an entry this build cannot read.
  static RoutineTaskSummary? tryFromJson(Object? json) {
    if (json case {'project': final String project, 'key': final String key}
        when project.isNotEmpty && key.isNotEmpty) {
      final status = RoutineStatus.fromWire(json['status']);
      final runner = RoutineRunner.fromWire(json['runner']);
      if (status == null || runner == null) return null;
      String? text(String key) => switch (json[key]) {
        final String value when value.isNotEmpty => value,
        _ => null,
      };
      return RoutineTaskSummary(
        project: project,
        key: key,
        title: json['title'] as String? ?? '',
        status: status,
        runner: runner,
        rule: text('rule'),
        next: switch (text('next')) {
          final String value => DateTime.tryParse(value),
          null => null,
        },
        nextReason: text('next_reason'),
        phase: RoutinePhase.fromWire(json['phase']),
        last: RoutineRunLine.tryFromJson(json['last']),
        unannounced: RoutineRunLine.tryFromJson(json['unannounced']),
        unannouncedOthers: (json['unannounced_others'] as num?)?.toInt() ?? 0,
        unannouncedThrough: text('unannounced_through'),
        session: text('session'),
        commandChanged: json['command_changed'] == true,
        editsOpen: (json['edits_open'] as num?)?.toInt() ?? 0,
        when: text('when'),
        due: switch (text('due')) {
          final String value => DateTime.tryParse(value),
          null => null,
        },
        onReturn: AwayReturn.fromWire(json['on_return']),
        run: text('run'),
        paused: RoutinePause.tryFromJson(json['paused']),
        pausable: json['pausable'] == true,
        lowered: json['lowered'] == true,
        asks: json['asks'] == true,
        once: json['once'] == true,
        manual: json['manual'] == true,
        inTerminal: RoutinePlace.fromWire(json['place']).inTerminal,
        deaf: {
          if (json['deaf'] case final Map<String, Object?> deaf)
            for (final MapEntry(key: kind, value: why) in deaf.entries)
              kind: ?RoutineDeafness.fromWire(why),
        },
        notWritten: text('not_written'),
      );
    }
    return null;
  }

  /// It with its run [paused], or going with none.
  RoutineTaskSummary withPaused(RoutinePause? paused) => RoutineTaskSummary(
    project: project,
    key: key,
    title: title,
    status: status,
    runner: runner,
    rule: rule,
    next: next,
    nextReason: nextReason,
    phase: phase,
    last: last,
    unannounced: unannounced,
    unannouncedOthers: unannouncedOthers,
    unannouncedThrough: unannouncedThrough,
    session: session,
    commandChanged: commandChanged,
    editsOpen: editsOpen,
    when: when,
    due: due,
    onReturn: onReturn,
    run: run,
    paused: paused,
    pausable: pausable,
    lowered: lowered,
    asks: asks,
    once: once,
    manual: manual,
    inTerminal: inTerminal,
    deaf: deaf,
    notWritten: notWritten,
  );

  final String project;

  /// Its key (task 426): a routine has no number.
  final String key;
  final String title;
  final RoutineStatus status;
  final RoutineRunner runner;
  final String? rule;
  final DateTime? next;
  final String? nextReason;

  /// The phase of the run going on; none when none.
  final RoutinePhase? phase;

  /// The last end, missed times left out.
  final RoutineRunLine? last;

  /// The most important end the window has not announced (found, then
  /// stopped, then failed), and how many others it has not.
  final RoutineRunLine? unannounced;
  final int unannouncedOthers;

  /// The latest of the ends not announced: one banner marks every one up
  /// to it (`routine_announced` with `through`).
  final String? unannouncedThrough;

  /// The session holding the run going on, as the tracker writes it.
  final String? session;

  /// Its runner and command are not those the owner saved: it runs no more
  /// until the owner allows them.
  final bool commandChanged;

  /// How many edits a session proposed wait for the owner (task 334): the
  /// row says it waits for them, as for an Allow.
  final int editsOpen;

  /// The condition over the rule (task 152): `away`, none for none.
  final String? when;

  /// When the run waiting for the owner to be away fell due.
  final DateTime? due;

  /// What its run does once the owner is back; none as the settings say.
  final AwayReturn? onReturn;

  /// The run going on, by its id: what the pause and the answer to its
  /// question name (task 152).
  final String? run;

  /// Why its command stands, and since when; none while it goes.
  final RoutinePause? paused;

  /// The owner may pause its run: a command is at work and can stand.
  final bool pausable;

  /// Its run goes at a lowered priority while the owner is at the Mac.
  final bool lowered;

  /// Its run asks what to do now that the owner is back.
  final bool asks;

  /// Its rule runs once (task 393): its sign, its rule's words and what
  /// its stop means are of a routine of one run.
  final bool once;

  /// It runs only when started (task 522).
  final bool manual;

  /// Its command runs in a terminal of the window's (task 522).
  final bool inTerminal;

  /// The kinds of its events that never come as things stand, and why (task
  /// 383).
  final Map<String, RoutineDeafness> deaf;

  /// Why the beginning of its run did not go into its file, so that nothing
  /// was started; none when it did (task 383).
  final String? notWritten;

  /// All it says: every snapshot reads it anew, and what shows the tasks is
  /// built only as one of them changes (#615).
  List<Object?> get _said => [
    project,
    key,
    title,
    status,
    runner,
    rule,
    next,
    nextReason,
    phase,
    last,
    unannounced,
    unannouncedOthers,
    unannouncedThrough,
    session,
    commandChanged,
    editsOpen,
    when,
    due,
    onReturn,
    run,
    paused,
    pausable,
    lowered,
    asks,
    once,
    manual,
    inTerminal,
    notWritten,
  ];

  @override
  bool operator ==(Object other) =>
      other is RoutineTaskSummary &&
      listEquals(other._said, _said) &&
      mapEquals(other.deaf, deaf);

  @override
  int get hashCode => Object.hashAll(_said);

  /// What starts it.
  RoutineKind get kind => manual
      ? RoutineKind.manual
      : once
      ? RoutineKind.once
      : RoutineKind.of(rule);

  /// It runs only while the owner is away.
  bool get whenAway => when == 'away';

  /// Its time came and it waits for the owner to be away: no run is going.
  bool get awaitingAway => phase == RoutinePhase.away;

  /// A run is going on.
  bool get running => phase != null && phase != RoutinePhase.away;

  /// A run is at work: going on, and not waiting for the window to start
  /// its session, as its pill says RUNNING (review round 3).
  bool get atWork => running && phase != RoutinePhase.waiting;

  /// Since when it is overdue at [now], or null when it is not: its time
  /// passed [WindowNumber.overdueAfter] ago and no run goes, or its run waits for the
  /// window.
  DateTime? overdueSince(
    DateTime now, [
    WindowValues values = const WindowValues(),
  ]) {
    if (status != RoutineStatus.open || commandChanged) return null;
    final next = this.next;
    if (next == null) return null;
    // Waiting for the owner to be away is no lateness (task 152).
    final waiting = phase == null || phase == RoutinePhase.waiting;
    // A Mac waking up runs the missed one at once: a little late is not.
    final late = values.time(WindowNumber.overdueAfter);
    if (!waiting || now.difference(next) < late) return null;
    return next;
  }
}

/// The pill of a periodic task's row.
enum RoutineRowState {
  /// Its session waits for the owner: a question or a permission; or a
  /// session's edit of it does (task 334).
  waitingForYou,
  running,

  /// The command of its run stands (task 152): the run goes on later.
  /// [paused] is its schedule's.
  standing,
  paused,

  /// The condition it waited for came.
  conditionMet,

  /// Its command was edited past the window: it waits for the owner's
  /// Allow.
  commandChanged,
  overdue,

  /// Its time came and it waits for the owner to be away (task 152): it
  /// waits for no one's press.
  awaitingAway,

  /// None of these: the row says only its rule and next time.
  idle;

  /// The state of [task] at [now]; [waitsForOwner] says whether a session
  /// by its holder waits for the owner.
  static RoutineRowState of(
    RoutineTaskSummary task,
    DateTime now, {
    bool Function(String holder)? waitsForOwner,
    WindowValues values = const WindowValues(),
  }) {
    if (task.running) {
      final session = task.session;
      if (task.phase == RoutinePhase.agent &&
          session != null &&
          (waitsForOwner?.call(session) ?? false)) {
        return waitingForYou;
      }
      if (task.phase != RoutinePhase.waiting) {
        return task.paused == null ? running : standing;
      }
    }
    switch (task.status) {
      // Its runs set each other off and it was paused for that: the owner is
      // to look (task 383).
      case RoutineStatus.paused:
        return task.last?.why == routineEventLoop ? waitingForYou : paused;
      // A routine of one run stops on what the owner should see, or on a
      // failure: it waits for them (task 393).
      case RoutineStatus.stopped:
        return task.once ? waitingForYou : conditionMet;
      case RoutineStatus.open || RoutineStatus.done || RoutineStatus.dropped:
        break;
    }
    if (task.commandChanged) return commandChanged;
    // A session's edit waits for the owner's press (task 334).
    if (task.editsOpen > 0) return waitingForYou;
    if (task.awaitingAway && task.status == RoutineStatus.open) {
      return awaitingAway;
    }
    if (task.overdueSince(now, values) != null) return overdue;
    return idle;
  }
}

/// Whether the owner is at the Mac, as the helper last read it (task 152),
/// and why runs for while he is away do not go: `owner here`, `on battery`,
/// `hot`; none when they may. The snapshot carries it only while an open
/// task waits for the owner to be away.
final class OwnerPresence {
  const OwnerPresence({required this.away, this.why, this.since, this.hold});

  /// None for a field this build cannot read.
  static OwnerPresence? tryFromJson(Object? json) => switch (json) {
    {'away': final bool away} => OwnerPresence(
      away: away,
      why: json['why'] as String?,
      since: switch (json['since']) {
        final String value => DateTime.tryParse(value),
        _ => null,
      },
      hold: json['hold'] as String?,
    ),
    _ => null,
  };

  final bool away;

  /// `locked`, `console`, `lid` or `idle`.
  final String? why;
  final DateTime? since;
  final String? hold;
}
