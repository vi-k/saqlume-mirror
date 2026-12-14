/// A periodic task of the tracker (task 84): a task that is never done but
/// runs again at its time, by a command, an agent's session or both. The
/// helper keeps the schedule; the window draws what the helper says of it.
library;

/// Where a periodic task stands, as its header says it.
enum PeriodicStatus {
  open,
  paused,

  /// The condition it waited for came: it runs no more until the owner
  /// says.
  stopped,
  done,
  dropped;

  static PeriodicStatus? fromWire(Object? value) => switch (value) {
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
enum PeriodicRunner {
  command,
  agent,

  /// A command, then an agent's session with what it printed.
  commandThenAgent;

  static PeriodicRunner? fromWire(Object? value) => switch (value) {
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

/// The phase of a run going on.
enum PeriodicPhase {
  command,

  /// It waits for the window to start its session.
  waiting,

  /// The window was asked to start its session; none took it yet.
  launching,
  agent;

  static PeriodicPhase? fromWire(Object? value) => switch (value) {
    'command' => command,
    'waiting' => waiting,
    'launching' => launching,
    'agent' => agent,
    _ => null,
  };
}

/// How a run ended.
enum PeriodicOutcome {
  nothing,
  found,
  stopped,
  failed,

  /// Times that passed with no run: the Mac slept, the helper was down or
  /// the run waited for the window.
  missed;

  static PeriodicOutcome? fromWire(Object? value) => switch (value) {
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
enum PeriodicTrigger {
  schedule,
  owner,
  trigger,
  catchUp;

  static PeriodicTrigger fromWire(Object? value) => switch (value) {
    'owner' => owner,
    'trigger' => trigger,
    'catch_up' => catchUp,
    _ => schedule,
  };
}

/// A line of a periodic task's history (`runs.jsonl`): one run's end, or
/// the times missed.
final class PeriodicRunLine {
  const PeriodicRunLine({
    required this.id,
    required this.started,
    required this.ended,
    required this.outcome,
    this.by = PeriodicTrigger.schedule,
    this.report = '',
    this.why,
    this.log,
    this.logPath,
    this.session,
    this.next,
    this.nextReason,
    this.announced = false,
  });

  /// One the helper wrote, or null for a line this build cannot read.
  static PeriodicRunLine? tryFromJson(Object? json) {
    if (json case {
      'id': final String id,
      'started': final String started,
      'ended': final String ended,
      'outcome': final outcomeName,
    }) {
      final outcome = PeriodicOutcome.fromWire(outcomeName);
      final from = DateTime.tryParse(started);
      final to = DateTime.tryParse(ended);
      if (outcome == null || from == null || to == null) return null;
      String? text(String key) => switch (json[key]) {
        final String value when value.isNotEmpty => value,
        _ => null,
      };
      return PeriodicRunLine(
        id: id,
        started: from,
        ended: to,
        outcome: outcome,
        by: PeriodicTrigger.fromWire(json['by']),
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
      );
    }
    return null;
  }

  /// `<task>-<n>`: the number of the run.
  final String id;
  final DateTime started;
  final DateTime ended;
  final PeriodicOutcome outcome;
  final PeriodicTrigger by;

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
}

/// A periodic task's `login` for the shared login of Claude Code, chosen
/// as such: a header with none takes the one a new session in its project
/// is offered first.
const periodicSharedLogin = 'shared';

/// A periodic task's header as the tracker's list carries it: the row and
/// the tab draw it.
final class TrackerPeriodic {
  const TrackerPeriodic({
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
  });

  /// None for a header this build cannot read.
  static TrackerPeriodic? tryFromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    final status = PeriodicStatus.fromWire(json['status']);
    final runner = PeriodicRunner.fromWire(json['runner']);
    if (status == null || runner == null) return null;
    String? text(String key) => switch (json[key]) {
      final String value when value.isNotEmpty => value,
      _ => null,
    };
    DateTime? moment(String key) => switch (text(key)) {
      final String value => DateTime.tryParse(value),
      null => null,
    };
    return TrackerPeriodic(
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
      phase: PeriodicPhase.fromWire(json['phase']),
      runStarted: moment('run_started'),
      phaseStarted: moment('phase_started'),
      runs: (json['runs'] as num?)?.toInt() ?? 0,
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

  final PeriodicStatus status;
  final PeriodicRunner runner;

  /// `every 30m`, `daily 09:00`, `weekdays 10:00`; none for a task that
  /// runs only when asked.
  final String? rule;
  final String? zone;

  /// The next run's time; none when there is none.
  final DateTime? next;
  final String? nextReason;
  final String? command;

  /// `claude` or `codex`.
  final String? agent;

  /// The folder of Claude Code's login a run's session starts under,
  /// [periodicSharedLogin] for the shared one; none for the one a new
  /// session in the project is offered first.
  final String? login;
  final String? model;

  /// The limit of a run, seconds.
  final int limit;

  /// The run going on, by its id; none when none.
  final String? run;
  final PeriodicPhase? phase;
  final DateTime? runStarted;
  final DateTime? phaseStarted;

  /// How many runs it has had.
  final int runs;

  /// The edit a session proposed that waits for the owner (task 334): its
  /// number, the session that proposed it (`claude <id>`) and its reason.
  final PeriodicEditOpen? editOpen;
}

/// A periodic task's edit waiting for the owner, as the list carries it.
typedef PeriodicEditOpen = ({int number, String? session, String reason});

/// What the helper's snapshot says of one periodic task of any project:
/// the window's block, banners and overdue mark read it, not the tracker,
/// for a task may live in a folder the window does not watch.
final class PeriodicTaskSummary {
  const PeriodicTaskSummary({
    required this.project,
    required this.number,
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
  });

  /// One the helper wrote, or null for an entry this build cannot read.
  static PeriodicTaskSummary? tryFromJson(Object? json) {
    if (json case {'project': final String project, 'number': final int number}
        when project.isNotEmpty) {
      final status = PeriodicStatus.fromWire(json['status']);
      final runner = PeriodicRunner.fromWire(json['runner']);
      if (status == null || runner == null) return null;
      String? text(String key) => switch (json[key]) {
        final String value when value.isNotEmpty => value,
        _ => null,
      };
      return PeriodicTaskSummary(
        project: project,
        number: number,
        title: json['title'] as String? ?? '',
        status: status,
        runner: runner,
        rule: text('rule'),
        next: switch (text('next')) {
          final String value => DateTime.tryParse(value),
          null => null,
        },
        nextReason: text('next_reason'),
        phase: PeriodicPhase.fromWire(json['phase']),
        last: PeriodicRunLine.tryFromJson(json['last']),
        unannounced: PeriodicRunLine.tryFromJson(json['unannounced']),
        unannouncedOthers: (json['unannounced_others'] as num?)?.toInt() ?? 0,
        unannouncedThrough: text('unannounced_through'),
        session: text('session'),
        commandChanged: json['command_changed'] == true,
        editsOpen: (json['edits_open'] as num?)?.toInt() ?? 0,
      );
    }
    return null;
  }

  final String project;
  final int number;
  final String title;
  final PeriodicStatus status;
  final PeriodicRunner runner;
  final String? rule;
  final DateTime? next;
  final String? nextReason;

  /// The phase of the run going on; none when none.
  final PeriodicPhase? phase;

  /// The last end, missed times left out.
  final PeriodicRunLine? last;

  /// The most important end the window has not announced (found, then
  /// stopped, then failed), and how many others it has not.
  final PeriodicRunLine? unannounced;
  final int unannouncedOthers;

  /// The latest of the ends not announced: one banner marks every one up
  /// to it (`periodic_announced` with `through`).
  final String? unannouncedThrough;

  /// The session holding the run going on, as the tracker writes it.
  final String? session;

  /// Its runner and command are not those the owner saved: it runs no more
  /// until the owner allows them.
  final bool commandChanged;

  /// How many edits a session proposed wait for the owner (task 334): the
  /// row says it waits for them, as for an Allow.
  final int editsOpen;

  /// A run is going on.
  bool get running => phase != null;

  /// A run is at work: going on, and not waiting for the window to start
  /// its session, as its pill says RUNNING (review round 3).
  bool get atWork => running && phase != PeriodicPhase.waiting;

  /// Since when it is overdue at [now], or null when it is not: its time
  /// passed [overdueAfter] ago and no run goes, or its run waits for the
  /// window.
  DateTime? overdueSince(DateTime now) {
    if (status != PeriodicStatus.open || commandChanged) return null;
    final next = this.next;
    if (next == null) return null;
    final waiting = phase == null || phase == PeriodicPhase.waiting;
    if (!waiting || now.difference(next) < overdueAfter) return null;
    return next;
  }

  /// How long past its time a periodic task is first shown overdue: a Mac
  /// waking up runs the missed one at once, and a little late is not.
  static const overdueAfter = Duration(minutes: 5);

  /// How long overdue it is announced with a banner.
  static const overdueAnnounced = Duration(minutes: 30);
}

/// The pill of a periodic task's row.
enum PeriodicRowState {
  /// Its session waits for the owner: a question or a permission; or a
  /// session's edit of it does (task 334).
  waitingForYou,
  running,
  paused,

  /// The condition it waited for came.
  conditionMet,

  /// Its command was edited past the window: it waits for the owner's
  /// Allow.
  commandChanged,
  overdue,

  /// None of these: the row says only its rule and next time.
  idle;

  /// The state of [task] at [now]; [waitsForOwner] says whether a session
  /// by its holder waits for the owner.
  static PeriodicRowState of(
    PeriodicTaskSummary task,
    DateTime now, {
    bool Function(String holder)? waitsForOwner,
  }) {
    if (task.running) {
      final session = task.session;
      if (task.phase == PeriodicPhase.agent &&
          session != null &&
          (waitsForOwner?.call(session) ?? false)) {
        return waitingForYou;
      }
      if (task.phase != PeriodicPhase.waiting) return running;
    }
    switch (task.status) {
      case PeriodicStatus.paused:
        return paused;
      case PeriodicStatus.stopped:
        return conditionMet;
      case PeriodicStatus.open || PeriodicStatus.done || PeriodicStatus.dropped:
        break;
    }
    if (task.commandChanged) return commandChanged;
    // A session's edit waits for the owner's press (task 334).
    if (task.editsOpen > 0) return waitingForYou;
    if (task.overdueSince(now) != null) return overdue;
    return idle;
  }
}
