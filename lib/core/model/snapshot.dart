import '../ipc/protocol_codec.dart';
import 'agent_session.dart';
import 'device_lease.dart';
import 'helper_numbers.dart';
import 'host_sample.dart';
import 'incident.dart';
import 'limit_call.dart';
import 'load_desk.dart';
import 'machine_load.dart';
import 'outside_queue.dart';
import 'project_queue.dart';
import 'protocol_values.dart';
import 'rate_limits.dart';
import 'routine_task.dart';
import 'setting_ask.dart';
import 'settings.dart';
import 'settings_problems.dart';
import 'sleep_state.dart';
import 'telegram_channel_state.dart';
import 'updates.dart';
import 'window_values.dart';

/// Whose process a consumer is. What the owner can do about a program depends on
/// it: his own he can stop, the system's he can only know about.
enum ProcessOrigin { owner, system }

/// One program and how many fully busy cores it is holding.
///
/// Cores rather than a share of the machine: `top` and Activity Monitor both say
/// what a process holds as a share of one core, and so does the threshold that
/// judges it. A fourteenth of that number, unlabelled, is what made the owner
/// read 0.5% beside `top`'s 8% and conclude the monitoring had stopped working.
class TopConsumer {
  const TopConsumer({
    required this.programName,
    required this.cpuCores,
    required this.origin,
    this.pid,
    this.startedAt,
    this.residentBytes,
    this.programPath,
    this.parentName,
    this.pinned = false,
    this.sessionId,
    this.sessionName,
    this.orphaned = false,
    this.buildDaemon,
    this.stopProtection,
  });

  final String programName;
  final double cpuCores;
  final ProcessOrigin origin;

  /// Which process this row is, and when it started — the pair, because a pid
  /// alone names whoever holds it now.
  ///
  /// Absent when the helper is older than this panel. The two ship in one
  /// bundle and are registered separately, so the owner's helper is regularly a
  /// build behind, and a row without this simply behaves as it did before it
  /// existed: no key of its own, and nothing offered to do to it.
  final int? pid;
  final DateTime? startedAt;

  /// What it holds in memory, and where it was started from, with the owner's
  /// home already folded to `~` by the helper. Absent from an older helper, and
  /// the path also from a process whose executable cannot be resolved.
  final int? residentBytes;
  final String? programPath;

  /// What started it: the one fact that tells eight `node` apart when the path
  /// cannot.
  final String? parentName;

  /// Whether the owner asked to see this program whatever it is doing. Said by
  /// the helper rather than worked out here from the settings: the helper
  /// composes the list, and a second composer would drift from the first.
  final bool pinned;

  /// The agent session this process came out of, or the session it is the
  /// agent's own process of, and what that session goes by.
  ///
  /// Both, because they answer different halves: the name is what the row and
  /// the card print, and the identifier is what the panel looks for among the
  /// sessions on screen to tell whether that session is still there. Absent on
  /// a process no session claimed or stands on, and from a helper too old to
  /// say.
  final String? sessionId;
  final String? sessionName;

  /// Whether this process outlived the tree a session claimed it in: launchd
  /// (on Linux the user's `systemd`) is its parent now, and nobody waits for
  /// what it does. The helper puts
  /// such rows in a group of their own under the busy ones, idle too — idle
  /// is how they went unseen. Said too of a build daemon that one let go
  /// started, though its parent lives. False from a helper too old to say.
  final bool orphaned;

  /// Which build daemon this process is, and nothing for every other one and
  /// from a helper too old to say. [programName] stays `java`, which a pin
  /// and an incident go by. An [orphaned] daemon is no orphan to the owner:
  /// Gradle lets its daemon go on purpose, and other builds come to it (task
  /// 524).
  final BuildDaemon? buildDaemon;

  /// Why the helper would refuse to stop this process, whatever it does, and
  /// nothing for one it can stop. The helper's own judge of a stop says it, so
  /// the row offers no stop that would only be refused (task 535). Nothing
  /// from a helper too old to say: the stop is offered, and refused in words.
  final StopProtection? stopProtection;

  /// Whether this is a build daemon its session let go of: [sessionName] says
  /// who started it, and not whose it is.
  bool get isDetachedDaemon => orphaned && buildDaemon != null;

  /// Which of the list's groups this process stands in. A pinned orphan or
  /// daemon stays with the pins, where the owner asked to see it.
  ConsumerGroup get group => pinned
      ? ConsumerGroup.pinned
      : !orphaned
      ? ConsumerGroup.busy
      : isDetachedDaemon
      ? ConsumerGroup.buildDaemons
      : ConsumerGroup.orphans;

  /// What this row is, when the wire says enough to tell. The panel keys its
  /// rows by this and holds a card to it; two processes of one program have one
  /// name and two identities.
  /// This row as it stands with [pinned] said of it.
  TopConsumer withPinned(bool pinned) => TopConsumer(
    programName: programName,
    cpuCores: cpuCores,
    origin: origin,
    pid: pid,
    startedAt: startedAt,
    residentBytes: residentBytes,
    programPath: programPath,
    parentName: parentName,
    pinned: pinned,
    sessionId: sessionId,
    sessionName: sessionName,
    orphaned: orphaned,
    buildDaemon: buildDaemon,
    stopProtection: stopProtection,
  );

  String? get identity => pid == null || startedAt == null
      ? null
      : processIdentity((pid: pid!, startedAt: startedAt!));

  /// The row of the processes block this process is drawn in: two processes
  /// of one program are two rows and one name, unless they are of one
  /// session — those are one row, `node ×3`, keyed by the session and the
  /// program. The orphans of a session stand in a group of their own under the
  /// busy rows, so they are a row of their own too, and so is each kind of
  /// build daemon, whose name is `java` too. The helper gathers and
  /// cuts the list by the same rows (`consumerComposition` in
  /// `native/Sources/SaqlumeCore/Runtime/LiveHelperDaemon+Sampling.swift`).
  String get rowKey => switch ((sessionId, identity)) {
    (final session?, _?) => [
      'session',
      session,
      if (orphaned) 'orphan',
      ?buildDaemon?.name,
      programName,
    ].join(':'),
    (_, final identity?) => identity,
    (_, null) => programName,
  };

  factory TopConsumer.fromJson(Map<String, Object?> json) => TopConsumer(
    programName: requiredString(json, 'program_name'),
    cpuCores: requiredDouble(json, 'cpu_cores'),
    // A word this build has no case for is the machine's own, not the owner's.
    // Whose a process is decides what the page offers him to do about it, and
    // not knowing is not a reason to promise him power over it.
    origin:
        enumFromWireName(json['origin'], ProcessOrigin.values) ??
        ProcessOrigin.system,
    // Absence is absence and anything else is a refusal, by the same rule the
    // rest of the models follow: a helper that never learned to say this leaves
    // it out, and a helper that says something unreadable is not to be guessed
    // at.
    pid: json['pid'] == null ? null : requiredInt(json, 'pid'),
    startedAt: json['started_at'] == null
        ? null
        : requiredDateTime(json, 'started_at'),
    residentBytes: json['resident_bytes'] == null
        ? null
        : requiredByteCount(json, 'resident_bytes'),
    programPath: optionalString(json, 'program_path'),
    parentName: optionalString(json, 'parent_name'),
    pinned: json['pinned'] == true,
    sessionId: optionalString(json, 'session_id'),
    sessionName: optionalString(json, 'session_name'),
    orphaned: json['orphaned'] == true,
    // A kind this build has no case for is a process like any other.
    buildDaemon: enumFromWireName(json['build_daemon'], BuildDaemon.values),
    // A reason this build has no words for leaves the stop, and the helper's
    // refusal says the rest.
    stopProtection: enumFromWireName(
      json['stop_protection'],
      StopProtection.values,
    ),
  );

  @override
  bool operator ==(Object other) =>
      other is TopConsumer &&
      other.programName == programName &&
      other.cpuCores == cpuCores &&
      other.origin == origin &&
      other.pid == pid &&
      other.startedAt == startedAt &&
      other.residentBytes == residentBytes &&
      other.programPath == programPath &&
      other.parentName == parentName &&
      other.pinned == pinned &&
      other.sessionId == sessionId &&
      other.sessionName == sessionName &&
      other.orphaned == orphaned &&
      other.buildDaemon == buildDaemon &&
      other.stopProtection == stopProtection;

  @override
  int get hashCode => Object.hash(
    programName,
    cpuCores,
    origin,
    pid,
    startedAt,
    residentBytes,
    programPath,
    parentName,
    pinned,
    sessionId,
    sessionName,
    orphaned,
    buildDaemon,
    stopProtection,
  );
}

/// A build daemon the helper knows by its command line (`BuildDaemonKind` in
/// `native/Sources/SaqlumeCore/Domain/BuildDaemons.swift`), by its name on
/// the wire.
enum BuildDaemon { gradle, kotlin }

/// Why a process is never stopped (`StopProtection` in
/// `native/Sources/SaqlumeCore/Control/StopPlan.swift`), by its name on the
/// wire: saqlume's own window, its helper, a terminal other sessions may run
/// in, or a vendor's shared server that all its sessions need.
enum StopProtection { saqlume, helper, terminal, service }

/// The groups of the list of processes, in the order they stand in.
enum ConsumerGroup { pinned, busy, buildDaemons, orphans }

/// A sleeping holder of tracker items with notes in its box that are to
/// wake it, as the helper names one in a snapshot (`tracker_owed`): an
/// unloaded conversation of Saqlume's own, which the window brings back
/// unseen and types the notes into (`SleeperWaker`). The helper has
/// weighed «once until read» already: one it names may be woken now.
final class TrackerOwed {
  const TrackerOwed({
    required this.holder,
    required this.serial,
    this.jobId,
    this.threadId,
    this.cwd,
  });

  /// As a tracker names its holder: `claude <id>`, `codex <thread>`.
  final String holder;

  /// Grows with each new note that wakes [holder]: a window woke it for a
  /// serial once, and wakes it again only for a greater one.
  final int serial;

  /// Claude Code's job, the name `claude attach` takes; none for codex.
  final String? jobId;

  /// Codex's thread, the name `codex resume` takes; none for Claude Code.
  final String? threadId;

  /// Where the conversation works, `~` for the owner's home.
  final String? cwd;

  /// One the helper wrote, or null for an entry this build cannot read.
  static TrackerOwed? tryFromJson(Object? json) {
    if (json is! Map<String, Object?>) return null;
    if (json case {'holder': final String holder, 'serial': final int serial}
        when holder.isNotEmpty) {
      String? text(String key) => switch (json[key]) {
        final String value when value.isNotEmpty => value,
        _ => null,
      };
      return TrackerOwed(
        holder: holder,
        serial: serial,
        jobId: text('job_id'),
        threadId: text('thread_id'),
        cwd: text('cwd'),
      );
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is TrackerOwed &&
      other.holder == holder &&
      other.serial == serial &&
      other.jobId == jobId &&
      other.threadId == threadId &&
      other.cwd == cwd;

  @override
  int get hashCode => Object.hash(holder, serial, jobId, threadId, cwd);

  @override
  String toString() =>
      'TrackerOwed($holder, $serial, job: $jobId, thread: $threadId)';
}

/// A note of a sleeping holder's box the window took to type in
/// (`tracker_notes_take`, task 277): lent, not taken for good. The helper
/// keeps it aside until the window says it went (`tracker_notes_done`) or
/// gives it back (`tracker_notes_return`), each by [id], and puts it back
/// into the box itself after two minutes. [text] is as the hook's bridge
/// would give it, `Saqlume: ` first; [id] is the helper's own name for it.
typedef TrackerNote = ({String id, String text});

class Snapshot {
  const Snapshot({
    required this.capturedAt,
    required this.host,
    required this.agents,
    required this.incidents,
    required this.settings,
    this.telegram = const TelegramChannelState(),
    this.sleep = const SleepState(),
    this.topConsumers = const [],
    this.systemProcessesVisible = false,
    this.pinnedNotRunning = const [],
    this.pinnedHidden = 0,
    this.ownerTerminal,
    this.hookConfigurationStamp = '',
    this.unloadedSessions = const [],
    this.viewers = const [],
    this.deviceLeases = const {},
    this.deviceQueues = const {},
    this.deviceLeaseJournal = const [],
    this.trackers = const {},
    this.taskChanges = const {},
    this.sessionWords = const {},
    this.movedRoutines = const {},
    this.trackerWorkflowMark = 0,
    this.trackerDirectoryMark = 0,
    this.liveSessions,
    this.sleepingSessions = const {},
    this.trackerOwed = const [],
    this.routineTasks = const [],

    this.rateLimits = const [],
    this.codexRateLimits,
    this.limitCalls = const [],
    this.settingsProblems,
    this.updates,
    this.windowSettings,
    this.windowValues,
    this.helperNumbers,
    this.settingAsks = const [],
    this.settingAsksMore = 0,
    this.loadDesk,
    this.machineLoad,
    this.deviceShutdowns = const {},
    this.queues,
    this.queueProposals = const [],
    this.outsideQueues = const [],
    this.presence,
  });

  final DateTime capturedAt;
  final HostSample host;

  /// At most [agentLimit]: the helper cuts the list there.
  final List<AgentSession> agents;

  /// Where the helper cuts [agents]. A list this long may have left out a
  /// session that is still there.
  static const agentLimit = 256;
  final List<Incident> incidents;
  final Settings settings;
  final TelegramChannelState telegram;

  /// What is actually being held, as opposed to what the owner asked for. See
  /// [SleepState].
  final SleepState sleep;

  /// The busiest programs on the machine, most first.
  final List<TopConsumer> topConsumers;

  /// Whether the helper could read the machine's own processes at all. False means
  /// the list above covers only the owner's, and the panel says so: an absent
  /// daemon would otherwise read as an idle one.
  final bool systemProcessesVisible;

  /// Pinned programs with nothing of that name running right now, and how many
  /// pinned processes did not fit the room the list has.
  ///
  /// Both are things only the helper can know — it sees every process, and this
  /// side sees seven. A pin that quietly showed nothing would read as a pin the
  /// panel forgot.
  final List<String> pinnedNotRunning;
  final int pinnedHidden;

  /// The terminal the owner is sitting in, as `ps` names it, and nothing when
  /// what is in front of him is not a terminal at all.
  ///
  /// One name on the snapshot rather than a flag on every row: the helper
  /// answers which terminal is in front, and which row that makes the one he is
  /// working in is a comparison this side can make. See
  /// `docs/records/2026-09-09-owner-terminal-highlight-design.md`.
  final String? ownerTerminal;

  /// One short word for the state of the agents' hook configurations.
  ///
  /// What stands in them is asked for rather than streamed — the answer costs
  /// the helper four files and the fingerprint of a seven-megabyte bridge — so
  /// this says whether asking again would tell anything new. Empty from a
  /// helper that predates it, which never moves and so asks for nothing.
  final String hookConfigurationStamp;

  /// The conversations Claude Code keeps without a process. Empty from a
  /// helper that predates them. See [UnloadedSession].
  final List<UnloadedSession> unloadedSessions;

  /// The tabs that show Claude Code's background conversations and are rows
  /// of their own. Empty from a helper that predates them. See
  /// [ViewerSession].
  final List<ViewerSession> viewers;

  /// The phones agent sessions or the owner hold, by the phone's own name —
  /// `ro.serialno` or the UDID, the identity the devices block tells its
  /// phones apart by. Empty from a helper that predates leases; a lease this
  /// build cannot read is left out, and its phone shows as free. See
  /// [DeviceLease].
  final Map<String, DeviceLease> deviceLeases;

  /// The lines for the devices that are not there and nobody holds, by the
  /// device's own name as in [deviceLeases]. Empty from a helper that predates
  /// a request for any of several. See [DeviceQueue].
  final Map<String, DeviceQueue> deviceQueues;

  /// What was done to phones no lease covered, newest first, as the helper
  /// kept it. Empty from a helper that predates the journal; an entry this
  /// build cannot read is left out. See [DeviceLeaseJournalEntry].
  final List<DeviceLeaseJournalEntry> deviceLeaseJournal;

  /// The revision of each project tracker the helper reads, by the main
  /// checkout's path. Empty from a helper that predates the tracker.
  final Map<String, int> trackers;

  /// How many times a task's work was parted since the helper began — taken,
  /// sent to review, returned, closed — by the project's main checkout: a
  /// tab of a task's changes asks again when it moves (task 452). Empty from
  /// a helper that keeps no changes.
  final Map<String, int> taskChanges;

  /// Moves when the helper holds a new word for a session at work in a
  /// project, by its main checkout: born of no change of the tracker's, it
  /// moves no revision, and the window reads the list that carries it
  /// (`words`) again by this (task 530). Empty before the first.
  final Map<String, int> sessionWords;

  /// The routines of a number the helper moved apart from the tasks (task
  /// 426), by project and number: their keys. The window moves its tabs and
  /// drafts of them to the key. Empty from a helper that moved none since it
  /// started, or that predates the move.
  final Map<String, Map<int, String>> movedRoutines;

  /// Moves when the workflow outside every project's folder changed: the
  /// owner's own `workflow.md` or the app's language. The Settings card and
  /// the tracker's workflow dialog read the files again when it moves. Zero
  /// from a helper that predates it.
  final int trackerWorkflowMark;

  /// Moves when the projects the helper knows trackers of changed: one came
  /// or went, was named anew or got a task (task 527). The window reads the
  /// directory again by it. Zero from a helper that has none.
  final int trackerDirectoryMark;

  /// Every session the helper called live as it published this snapshot,
  /// as a tracker writes its holder (`claude <id>`, `codex <thread>`) and in
  /// lower case. The tracker judges a holder by it (`windowTrackerSessions`),
  /// as the helper's desk judges one: a Codex thread no row shows is live,
  /// a row the helper no longer counts is not. Null from a helper that
  /// predates it, and the tracker judges by the rows as it did.
  final Set<String>? liveSessions;

  /// The holders whose session sleeps, keyed as [liveSessions] is: an
  /// unloaded conversation of Saqlume's own (`UnloadedSession.own`),
  /// Claude Code's by its conversation, codex's by its thread. The tracker
  /// counts them live beside [liveSessions] (task 277). Empty from a
  /// helper that predates them.
  final Set<String> sleepingSessions;

  /// The sleeping holders the helper has notes for that are to wake them,
  /// the window to bring each back unseen and type the notes in (task
  /// 277). Empty from a helper that predates them; an entry this build
  /// cannot read is left out. See [TrackerOwed].
  final List<TrackerOwed> trackerOwed;

  /// The periodic tasks of every project the helper knows (task 84): the
  /// window's block, banners and overdue mark read them, for a task may live
  /// in a folder the window does not watch. Empty from a helper that
  /// predates them; an entry this build cannot read is left out.
  final List<RoutineTaskSummary> routineTasks;

  /// The Claude Code limits each login last reported, the shared login first.
  /// Empty from a helper that predates them; an entry this build cannot read
  /// is left out. See [LoginRateLimits].
  final List<LoginRateLimits> rateLimits;

  /// The limits of the codex subscription its conversations' files last
  /// said, with no account slot: the helper knows one codex account. None
  /// before any codex thread said them, from a helper that predates them,
  /// and when this build cannot read them.
  final LoginRateLimits? codexRateLimits;

  /// What there is to tell the owner about those limits (task 446): the
  /// thresholds that stand, and the resets of the last day. Empty from a
  /// helper that predates them; an entry this build cannot read is left out.
  final List<LimitCall> limitCalls;

  /// What is wrong in the owner's settings file (task 558); null when nothing
  /// is, and from a helper that keeps none.
  final SettingsProblems? settingsProblems;

  /// What the helper knows of new releases (task 520); null from one that
  /// predates them.
  final Updates? updates;

  /// The settings the window lives by, each as it is in force (task 561);
  /// null from a helper that predates them.
  final Map<String, Object?>? windowSettings;

  /// What the window is told of its numbers and shortcuts (task 564); null
  /// from a helper that predates them.
  final WindowValues? windowValues;

  /// The helper's numbers the window says ([HelperNumber]); null from a helper
  /// that predates them.
  final Map<String, int>? helperNumbers;

  /// The changes of the settings under the owner's lock that wait for their
  /// press, the oldest first, and how many more there are.
  final List<SettingAsk> settingAsks;
  final int settingAsksMore;

  /// The heavy runs' desk: who holds its places, who waits, whether the
  /// owner holds the queue. None from a helper that keeps no desk, before
  /// the desk is up, and when this build cannot read it. See [LoadDesk].
  final LoadDesk? loadDesk;

  /// What loads this machine (task 606). None from a helper that does not
  /// count it, and while nothing is watched. See [MachineLoad].
  final MachineLoad? machineLoad;

  /// See [deviceShutdownsFromJson].
  final Map<String, bool> deviceShutdowns;

  /// The projects' queues, by project and name (task 544). Null from a helper
  /// that shows none: it would take a press on a queue for one on the runs'
  /// desk, so nothing is offered then.
  final List<ProjectQueue>? queues;

  /// What sessions ask the owner about queues, the oldest first.
  final List<QueueProposal> queueProposals;

  /// The queues shown and not kept, as the owner allowed them (task 604).
  final List<OutsideQueue> outsideQueues;

  /// Whether the owner is at the Mac and why runs for while he is away do
  /// not go (task 152); none while no task waits for that, and from a
  /// helper that predates it.
  final OwnerPresence? presence;

  /// What the block of agents draws: the sessions, and after them the
  /// conversations with no process and the tabs that show conversations, as
  /// rows of their own. Only the block and its card read them; nothing that
  /// acts on a process sees them.
  List<AgentSession> get agentRows => [
    ...agents,
    for (final unloaded in unloadedSessions) unloaded.asRow,
    for (final viewer in viewers) viewer.asRow,
  ];

  /// This snapshot with no row on a terminal it has lost, [leaders] being the
  /// processes the window's own terminals were opened with, by name.
  ///
  /// A terminal closed is the next one's by the same name, and the helper
  /// names it for the session that had it for a scan or two more: longer when
  /// a scan fails. The name alone took that session for the one just opened:
  /// what the owner wrote in its Conversation went into the other's draft and
  /// the field was empty, «при создании новой сессии, если быстро
  /// переключиться на Беседу и начать писать, через какое-то время промпт
  /// стирается» (the owner's task 528). Such a row is in no terminal, and a
  /// viewer, which is its terminal, is no row. One with no leader is of a
  /// helper too old to say, and keeps its terminal.
  Snapshot onTerminals(Map<String, int> leaders) {
    bool lost(String? tty, int? leader) =>
        leader != null && (leaders[tty] ?? leader) != leader;
    if (!agents.any((row) => lost(row.tty, row.ttyLeader)) &&
        !viewers.any((viewer) => lost(viewer.tty, viewer.ttyLeader))) {
      return this;
    }
    return Snapshot(
      capturedAt: capturedAt,
      host: host,
      agents: List.unmodifiable([
        for (final row in agents)
          lost(row.tty, row.ttyLeader) ? row.withoutTty() : row,
      ]),
      incidents: incidents,
      settings: settings,
      telegram: telegram,
      sleep: sleep,
      topConsumers: topConsumers,
      systemProcessesVisible: systemProcessesVisible,
      pinnedNotRunning: pinnedNotRunning,
      pinnedHidden: pinnedHidden,
      ownerTerminal: ownerTerminal,
      hookConfigurationStamp: hookConfigurationStamp,
      unloadedSessions: unloadedSessions,
      viewers: List.unmodifiable([
        for (final viewer in viewers)
          if (!lost(viewer.tty, viewer.ttyLeader)) viewer,
      ]),
      deviceLeases: deviceLeases,
      deviceQueues: deviceQueues,
      deviceLeaseJournal: deviceLeaseJournal,
      trackers: trackers,
      sessionWords: sessionWords,
      taskChanges: taskChanges,
      movedRoutines: movedRoutines,
      trackerWorkflowMark: trackerWorkflowMark,
      trackerDirectoryMark: trackerDirectoryMark,
      liveSessions: liveSessions,
      sleepingSessions: sleepingSessions,
      trackerOwed: trackerOwed,
      routineTasks: routineTasks,
      rateLimits: rateLimits,
      codexRateLimits: codexRateLimits,
      limitCalls: limitCalls,
      settingsProblems: settingsProblems,
      updates: updates,
      windowSettings: windowSettings,
      windowValues: windowValues,
      helperNumbers: helperNumbers,
      settingAsks: settingAsks,
      settingAsksMore: settingAsksMore,
      loadDesk: loadDesk,
      machineLoad: machineLoad,
      deviceShutdowns: deviceShutdowns,
      queues: queues,
      queueProposals: queueProposals,
      outsideQueues: outsideQueues,
      presence: presence,
    );
  }

  factory Snapshot.fromJson(Map<String, Object?> json) => Snapshot(
    capturedAt: requiredDateTime(json, 'captured_at'),
    host: HostSample.fromJson(requiredObject(json, 'host')),
    agents: List.unmodifiable(
      requiredObjectList(json, 'agents').map(AgentSession.fromJson),
    ),
    incidents: List.unmodifiable(
      requiredObjectList(json, 'incidents').map(Incident.fromJson),
    ),
    settings: Settings.fromJson(requiredObject(json, 'settings')),
    telegram: switch (json['telegram']) {
      final Map<String, Object?> value => TelegramChannelState.fromJson(value),
      _ => const TelegramChannelState(),
    },
    sleep: switch (json['sleep']) {
      final Map<String, Object?> value => SleepState.fromJson(value),
      _ => const SleepState(),
    },
    topConsumers: List.unmodifiable([
      for (final item in (json['top_consumers'] as List<Object?>? ?? const []))
        if (item is Map<String, Object?>) TopConsumer.fromJson(item),
    ]),
    systemProcessesVisible: json['system_processes_visible'] == true,
    pinnedNotRunning: List.unmodifiable([
      for (final item
          in _pinned(json)['not_running'] as List<Object?>? ?? const [])
        if (item is String) item,
    ]),
    pinnedHidden: switch (_pinned(json)['hidden']) {
      final int hidden when hidden > 0 => hidden,
      _ => 0,
    },
    ownerTerminal: json['owner_terminal'] == null
        ? null
        : requiredString(json, 'owner_terminal'),
    hookConfigurationStamp: switch (json['hook_configuration_stamp']) {
      final String stamp => stamp,
      _ => '',
    },
    unloadedSessions: List.unmodifiable([
      for (final item
          in (json['unloaded_sessions'] as List<Object?>? ?? const []))
        if (item is Map<String, Object?>) UnloadedSession.fromJson(item),
    ]),
    viewers: List.unmodifiable([
      for (final item in (json['viewers'] as List<Object?>? ?? const []))
        if (item is Map<String, Object?>) ViewerSession.fromJson(item),
    ]),
    deviceLeases: Map.unmodifiable({
      for (final lease in _leases(json)) lease.device: lease,
    }),
    deviceQueues: Map.unmodifiable({
      for (final queue in [
        for (final item in switch (json['device_queues']) {
          final List<Object?> list => list,
          _ => const <Object?>[],
        })
          ?DeviceQueue.tryFromJson(item),
      ])
        queue.device: queue,
    }),
    deviceLeaseJournal: List.unmodifiable([
      for (final item in switch (json['device_lease_journal']) {
        final List<Object?> list => list,
        _ => const <Object?>[],
      })
        ?DeviceLeaseJournalEntry.tryFromJson(item),
    ]),
    trackers: Map.unmodifiable({
      for (final item in switch (json['trackers']) {
        final List<Object?> list => list,
        _ => const <Object?>[],
      })
        if (item case {
          'project': final String project,
          'revision': final int revision,
        })
          project: revision,
    }),
    taskChanges: Map.unmodifiable({
      for (final item in switch (json['trackers']) {
        final List<Object?> list => list,
        _ => const <Object?>[],
      })
        if (item case {
          'project': final String project,
          'changes': final int changes,
        })
          project: changes,
    }),
    sessionWords: Map.unmodifiable({
      for (final item in switch (json['trackers']) {
        final List<Object?> list => list,
        _ => const <Object?>[],
      })
        if (item case {
          'project': final String project,
          'words': final int words,
        })
          project: words,
    }),
    movedRoutines: Map.unmodifiable({
      for (final item in switch (json['trackers']) {
        final List<Object?> list => list,
        _ => const <Object?>[],
      })
        if (item case {
          'project': final String project,
          'moved_routines': final Map<String, Object?> moved,
        })
          project: Map<int, String>.unmodifiable({
            for (final MapEntry(:key, :value) in moved.entries)
              if ((int.tryParse(key), value)
                  case (final int number?, final String routine)
                  when number > 0 && routine.isNotEmpty)
                number: routine,
          }),
    }),
    trackerWorkflowMark: switch (json['tracker_workflow_mark']) {
      final int mark => mark,
      _ => 0,
    },
    trackerDirectoryMark: switch (json['tracker_directory_mark']) {
      final int mark => mark,
      _ => 0,
    },
    liveSessions: switch (json['live_sessions']) {
      final List<Object?> list => Set.unmodifiable({
        for (final item in list)
          if (item is String) item.toLowerCase(),
      }),
      _ => null,
    },
    sleepingSessions: switch (json['sleeping_sessions']) {
      final List<Object?> list => Set.unmodifiable({
        for (final item in list)
          if (item is String) item.toLowerCase(),
      }),
      _ => const {},
    },
    trackerOwed: List.unmodifiable([
      for (final item in switch (json['tracker_owed']) {
        final List<Object?> list => list,
        _ => const <Object?>[],
      })
        ?TrackerOwed.tryFromJson(item),
    ]),
    routineTasks: List.unmodifiable([
      for (final item in switch (json['routine_tasks']) {
        final List<Object?> list => list,
        _ => const <Object?>[],
      })
        ?RoutineTaskSummary.tryFromJson(item),
    ]),

    rateLimits: List.unmodifiable([
      for (final item in switch (json['rate_limits']) {
        final List<Object?> list => list,
        _ => const <Object?>[],
      })
        ?LoginRateLimits.tryFromJson(item),
    ]),
    codexRateLimits: switch (json['codex_rate_limits']) {
      null => null,
      final Object entry => LoginRateLimits.tryFromJson(entry),
    },
    limitCalls: List.unmodifiable([
      for (final item in switch (json['limit_calls']) {
        final List<Object?> list => list,
        _ => const <Object?>[],
      })
        ?LimitCall.tryFromJson(item),
    ]),
    settingsProblems: SettingsProblems.tryFromJson(json['settings_problems']),
    updates: Updates.tryFromJson(json['updates']),
    windowSettings: switch (json['window_settings']) {
      final Map<String, Object?> values => values,
      _ => null,
    },
    windowValues: WindowValues.fromJson(json['window_values']),
    helperNumbers: HelperNumber.fromJson(json['helper_values']),
    settingAsks: List.unmodifiable([
      if (json['setting_asks'] case final List<Object?> asks)
        for (final ask in asks) ?SettingAsk.tryFromJson(ask),
    ]),
    settingAsksMore: switch (json['setting_asks_more']) {
      final int more when more > 0 => more,
      _ => 0,
    },
    loadDesk: LoadDesk.tryFromJson(json['load_desk']),
    machineLoad: MachineLoad.tryFromJson(json['machine_load']),
    deviceShutdowns: deviceShutdownsFromJson(json['device_shutdowns']),
    queues: switch (json['queues']) {
      final List<Object?> queues => List.unmodifiable([
        for (final queue in queues) ?ProjectQueue.tryFromJson(queue),
      ]),
      _ => null,
    },
    queueProposals: List.unmodifiable([
      if (json['queue_proposals'] case final List<Object?> proposals)
        for (final proposal in proposals) ?QueueProposal.tryFromJson(proposal),
    ]),
    outsideQueues: List.unmodifiable([
      if (json['outside_queues'] case final List<Object?> queues)
        for (final queue in queues) ?OutsideQueue.tryFromJson(queue),
    ]),
    presence: OwnerPresence.tryFromJson(json['presence']),
  );

  /// The leases the helper sent that this build can read.
  static Iterable<DeviceLease> _leases(Map<String, Object?> json) => [
    for (final item in switch (json['device_leases']) {
      final List<Object?> list => list,
      _ => const <Object?>[],
    })
      ?DeviceLease.tryFromJson(item),
  ];

  /// What the helper said about the pins that are not rows, or nothing at all
  /// from a helper that knew no pins.
  static Map<String, Object?> _pinned(Map<String, Object?> json) =>
      switch (json['pinned']) {
        final Map<String, Object?> value => value,
        _ => const {},
      };
}
