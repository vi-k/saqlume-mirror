import Foundation

/// One program and what it is holding right now.
///
/// The answer to a question the owner had to give up on: `WindowServer` sat at
/// nearly half a core for hours and the panel said nothing, because nothing on it
/// listed processes at all. Whose the process is travels with it — it is what
/// decides whether the owner can do anything about it.
struct TopConsumer: Codable, Equatable, Sendable {
    let programName: String

    /// Fully busy cores, not a share of the machine.
    ///
    /// The share was the wrong measure to send: `top` and Activity Monitor both
    /// say what a process holds as a share of one core, and so does the threshold
    /// that judges it — «0.25 cores». The panel was the only place speaking a
    /// fourteenth of that number, and it did not say so, so the owner read 0.5%
    /// beside `top`'s 8% and concluded the monitoring had stopped working.
    let cpuCores: CoreEquivalents
    let origin: ProcessOrigin

    /// Which process this row is, and it is a pair rather than a pid: a pid alone
    /// names whoever holds it now, and the panel keys its rows by this.
    let pid: Int32
    let startedAt: Date

    /// What it holds in memory. The panel drew a memory chart and named nobody in
    /// it; this is the other half of «who is eating the machine».
    let residentBytes: UInt64

    /// The program, as the owner would write the path, with his home as `~`.
    /// Absent when the executable cannot be resolved — a process can outlive the
    /// file it was started from.
    let programPath: String?

    /// What started it. The one fact that tells eight `node` apart when the path
    /// cannot: one belongs to the editor, one to a build, one to an agent.
    let parentName: String?

    /// Whether the owner asked to see this program whatever it is doing. The
    /// panel draws the pinned rows first and a line under them, and it is told
    /// which they are rather than working it out from the settings a second
    /// time: the list is composed here, and a second composer would drift.
    let pinned: Bool

    /// The agent session this process came out of, when one claimed it, and what
    /// that session goes by. A pair rather than either alone: the identifier
    /// answers whether the session is still on the panel, and the name is what
    /// the card can print when it is not — which is the case the pair is for, a
    /// process left burning behind a session that has ended.
    ///
    /// Absent on a process no session claimed: another user's, the owner's own
    /// from a shell, and the agent's own root process, which is a session rather
    /// than something a session started.
    var sessionID: String?
    var sessionName: String?

    /// Whether this process outlived the tree it was claimed in: a session
    /// claimed it, it is not a session itself, and an adopter is its parent
    /// now: launchd, or on Linux the user's `systemd` (`ProcessAdopters`).
    /// Its own parent died and nobody waits for what it does — three
    /// `flutter_tester` of a test run killed under them sat this way for an
    /// hour and a half on 2026-11-05, idle, and the list, which took only busy
    /// processes, never showed them. The owner's word that day, «можем
    /// показать в процессах сирот?». Said too of a build daemon that one let
    /// go started, a Kotlin one of Gradle's: it is let go with it, though its
    /// parent lives.
    ///
    /// `true` or absent on the wire, never `false`: a helper too old to know
    /// says nothing, the way a process that is no orphan does.
    let orphaned: Bool?

    /// Which build daemon this process is, `gradle` or `kotlin`
    /// (`BuildDaemonKind.wireName`), and nothing for every other process. The
    /// name stays `java`, which a pin and an incident go by; the window says
    /// the daemon's. An `orphaned` one is no orphan to the owner: Gradle lets
    /// its daemon go on purpose, and builds of other sessions come to it. The
    /// owner's word of 2026-12-26, «но 9280 отмечен сиротой» (task 524).
    let buildDaemon: String?

    /// Why a stop of this process is always refused (`StopProtection`), and
    /// nothing for one that can be stopped: the window offers no stop for a
    /// protected process and says why (task 535).
    let stopProtection: String?

    init(
        programName: String,
        cpuCores: CoreEquivalents,
        origin: ProcessOrigin,
        pid: Int32,
        startedAt: Date,
        residentBytes: UInt64,
        programPath: String?,
        parentName: String?,
        pinned: Bool = false,
        sessionID: String? = nil,
        sessionName: String? = nil,
        orphaned: Bool = false,
        buildDaemon: BuildDaemonKind? = nil,
        stopProtection: StopProtection? = nil
    ) {
        self.programName = programName
        self.cpuCores = cpuCores
        self.origin = origin
        self.pid = pid
        self.startedAt = startedAt
        self.residentBytes = residentBytes
        self.programPath = programPath
        self.parentName = parentName
        self.pinned = pinned
        self.sessionID = sessionID
        self.sessionName = sessionName
        self.orphaned = orphaned ? true : nil
        self.buildDaemon = buildDaemon?.wireName
        self.stopProtection = stopProtection?.rawValue
    }

    /// `sessionID` here and `session_id` on the wire: the snake-case strategies
    /// are not each other's inverse about an acronym — the name encodes to
    /// `session_id` and `session_id` decodes back to `sessionId` — so the key is
    /// spelled out the way the round trip needs it, as `ruleID` is on an incident.
    private enum CodingKeys: String, CodingKey {
        case programName
        case cpuCores
        case origin
        case pid
        case startedAt
        case residentBytes
        case programPath
        case parentName
        case pinned
        case sessionID = "sessionId"
        case sessionName
        case orphaned
        case buildDaemon
        case stopProtection
    }
}

/// What became of the owner's pins this cycle, beyond the rows themselves.
///
/// Both halves are things only the composer of the list can know: whether a
/// pinned program is running at all, and how many of its processes had to be
/// left out. A list cut short says so in this project, and a pin that quietly
/// showed nothing would read as a pin that was forgotten.
struct PinnedPrograms: Codable, Equatable, Sendable {
    /// Pinned programs with no process of that name on the machine right now.
    let notRunning: [String]

    /// How many pinned processes did not fit the room the list has.
    let hidden: Int

    init(notRunning: [String] = [], hidden: Int = 0) {
        self.notRunning = notRunning
        self.hidden = max(hidden, 0)
    }
}

struct Snapshot: Codable, Equatable, Sendable {
    let capturedAt: Date
    let host: HostSample
    private(set) var agents: [AgentSession]
    let incidents: [Incident]
    let settings: Settings
    /// Sibling of `settings` rather than part of it: settings travel back to the
    /// helper whole on every change, and these are facts the owner does not set.
    let telegram: TelegramChannelState

    /// What is actually being held, for the same reason and by the same rule as
    /// `telegram`. The tile used to read the mode out of `settings`, which
    /// answers what the owner asked for rather than what he is getting.
    let sleep: SleepState
    /// The busiest programs on the machine, most first. Seven of them: enough to
    /// answer who is eating the machine, few enough to read at a glance.
    let topConsumers: [TopConsumer]
    /// Whether the machine's own processes could be read at all this cycle. False
    /// says the list covers only what belongs to the owner — and the panel says so
    /// too, because showing half a picture as a whole one would have the owner read
    /// an absent daemon as an idle one.
    let systemProcessesVisible: Bool

    /// What became of the pins that are not rows: programs that are not running,
    /// and processes that did not fit.
    let pinned: PinnedPrograms

    /// The terminal the owner is sitting in, as `ps` names it, and nothing when
    /// what is in front of him is not a terminal at all.
    ///
    /// One name on the snapshot rather than a flag on every session: the helper
    /// answers which terminal is in front, and which row that makes the one he
    /// is working in is a single comparison the panel can make for itself. Read
    /// when the snapshot is published, never carried over from the last one.
    /// See `docs/records/2026-09-09-owner-terminal-highlight-design.md`.
    let ownerTerminal: String?

    /// One short word for the state of the hook configurations, so the panel can
    /// ask what stands in them when something moved and not otherwise.
    ///
    /// The answer to that question is asked for rather than streamed — it costs
    /// four files and the fingerprint of a seven-megabyte bridge — and the panel
    /// used to ask it only when it connected, when the owner opened the page,
    /// and after a button of its own. An application left up for a week met none
    /// of those, so a hook that stopped running in the meantime went unsaid.
    /// Empty from a helper that predates this, which reads as «never moved» and
    /// leaves that panel exactly as it was.
    let hookConfigurationStamp: String

    /// The conversations Claude Code keeps without a process, beside the rows
    /// that are processes. See `UnloadedSession`. Empty from a helper that
    /// predates them, which is the panel as it was.
    private(set) var unloadedSessions: [UnloadedSession]

    /// The tabs that show Claude Code's background sessions and are rows of
    /// their own, beside the rows that are conversations. See `ViewerSession`.
    /// Empty from a helper that predates them, which is the panel as it was.
    let viewers: [ViewerSession]

    /// The test phones held right now, with who holds each until when and who
    /// waits for it. Only leases in force: one that ran out is gone from the
    /// panel when it runs out, not when the desk's timer next turns. Empty from
    /// a helper that predates leases, which is the panel as it was.
    let deviceLeases: [DeviceLeaseEntry]

    /// The devices nobody holds and nobody can use now, a simulator shut down
    /// or a phone away, that sessions wait for (task 549). Empty from a
    /// helper before them.
    let deviceQueues: [DeviceQueueEntry]

    /// The installs and uninstalls the guard let through for sessions holding
    /// no lease on the phone, newest first, every phone's in one list. Empty
    /// from a helper that predates the journal, which is the panel as it was.
    let deviceLeaseJournal: [DeviceLeaseJournalEntry]

    /// The revision of each project tracker the helper reads, one per
    /// project the window has asked about since the helper started. The
    /// window reads a list again when its revision moves, the edits made
    /// outside the helper included. Empty from a helper that predates the
    /// tracker, which is a window that reads nothing again.
    let trackers: [SnapshotTracker]

    /// Moves whenever the workflow that lies outside every project's folder
    /// changed: the owner's own `workflow.md` or the app's language. The
    /// window's Settings card and the tracker's workflow dialog read the
    /// files again when it moves. Zero from a helper that predates it.
    let trackerWorkflowMark: Int

    /// Moves whenever a project with a tracker came or went, was named anew
    /// or got a task (task 527): the window reads the directory again
    /// (`tracker_directory`) and draws the links to other projects' tasks by
    /// it. Zero from a helper that predates it.
    let trackerDirectoryMark: Int

    /// Every session the helper calls live as it publishes the snapshot, as
    /// a tracker's holder is written (`claude <id>`, `codex <thread>`, in
    /// lower case): `LiveHelperDaemon.liveHolders`. The window's tracker
    /// judges a holder by it, so that ▶, «Accept» and whom the owner's word
    /// goes to follow the rule the helper's desk refuses by. Set where the
    /// snapshot is published, never carried over. Nil from a helper that
    /// predates it, and the window judges by its rows as it did.
    private(set) var liveSessions: [String]?

    /// Every holder asleep as the helper publishes the snapshot: a grey row
    /// of the owner's names its conversation (`LiveHelperDaemon.asleep`),
    /// written as `liveSessions` are. The tracker calls it live, the lease
    /// desk does not (task 277); the window's tracker judges a holder by
    /// both lists. Set where the snapshot is published, never carried over;
    /// nil when none sleeps, and from a helper that predates it.
    private(set) var sleepingSessions: [String]?

    /// The holders asleep the window is to wake now: each has notes in its
    /// tracker's box that wake it, and has read since it was last woken
    /// (`LiveHelperDaemon.trackerOwed`, task 277). Set where the snapshot is
    /// published, never carried over; nil when nobody is owed, and from a
    /// helper that predates it.
    private(set) var trackerOwed: [TrackerOwed]?
    /// The periodic tasks of every project the helper knows (task 84), each
    /// with its state, its last end and what the window has not announced:
    /// the window watches only the trackers it opened. No field for none.
    private(set) var routineTasks: [RoutineSummary]?

    /// The Claude Code limits each login last reported through its status
    /// line, one entry per login, in the order of the account slot with the
    /// shared login first. Empty from a helper that predates them, and while
    /// no status line has spoken.
    let rateLimits: [LoginRateLimits]

    /// The limits of the codex subscription its conversations' files last
    /// said (`CodexRateLimitBook`), without an account slot. Set where the
    /// snapshot is published, from the book as it is then
    /// (`LiveHelperDaemon.publish`), never carried over; nil before any
    /// thread said them, and from a helper that predates them.
    private(set) var codexRateLimits: LoginRateLimits?

    /// What there is to tell about the limits (`LimitCallBook.calls`), for
    /// the window's banners. Set where the snapshot is published; empty from
    /// a helper that predates it.
    private(set) var limitCalls: [LimitCall] = []

    /// What is wrong in the owner's settings file (task 558), for the window's
    /// banner; nil when nothing is. Set where the snapshot is published.
    private(set) var settingsProblems: SettingsProblems?

    /// What there is to say of updates (task 520). Set where the snapshot is
    /// published; nil from a helper that predates it.
    private(set) var updates: UpdatesShown?

    /// The settings the window lives by, each as it is in force (task 561):
    /// the window lays them over its own copy. Set where the snapshot is
    /// published; nil from a helper that predates them.
    private(set) var windowSettings: [String: JSONValue]?

    /// The numbers of the helper's the window says in its words, by the keys of
    /// their settings (task 562); nil from a helper that predates them, and the
    /// window says the defaults.
    private(set) var helperValues: [String: Int]?

    /// The window's numbers and shortcuts the owner changed, by the keys of
    /// their settings (task 564): what is not here is at its default, which the
    /// window knows. Nil from a helper that predates them, and the window keeps
    /// what it was told last.
    private(set) var windowValues: [String: JSONValue]?

    /// The changes of settings under the owner's lock that wait for their
    /// press (task 560), the oldest first; nil when none does. Beyond the
    /// first few they are only counted.
    private(set) var settingAsks: [SettingAskShown]?
    private(set) var settingAsksMore: Int?

    /// The load desk (task 148): who holds the two places of heavy runs, who
    /// waits, which places runs outside the desk hold, whether the owner
    /// holds the queue. Set where the snapshot is published, from the desk
    /// as it was last told (`LiveHelperDaemon.publish`), never carried over;
    /// nil before the desk is up, and from a helper that predates it.
    private(set) var loadDesk: LoadDeskState?

    /// The projects' queues and who stands in them (task 544), by project and
    /// name. Set where the snapshot is published; nil before the desks are up
    /// and from a helper whose routes take no queue: the window draws no
    /// buttons then.
    private(set) var queues: [ProjectQueueState]?

    /// What sessions ask the owner about queues, the oldest first; nil when
    /// nothing waits.
    private(set) var queueProposals: [QueueProposalShown]?

    /// The queues shown and not kept (task 604): the window runs their
    /// commands. Nil from a helper that predates them.
    private(set) var outsideQueues: [OutsideQueueShown]?

    /// Whether the owner is at the Mac and why the gate of runs for while
    /// he is away is shut (task 152). Set where the snapshot is published,
    /// only while an open task waits for the owner to be away; nil else,
    /// and from a helper that predates it.
    private(set) var presence: SnapshotPresence?

    /// What loads this machine, by session, device and service (task 606). Nil
    /// before a cycle counted it, and from a helper that does not.
    private(set) var machineLoad: MachineLoad?
    /// The simulators and emulators the owner is turning off, and those that
    /// did not go (task 606).
    private(set) var deviceShutdowns: [DeviceShutdown]?

    init(
        capturedAt: Date,
        host: HostSample,
        agents: [AgentSession],
        incidents: [Incident],
        settings: Settings,
        telegram: TelegramChannelState = TelegramChannelState(),
        sleep: SleepState = .notHolding,
        topConsumers: [TopConsumer] = [],
        systemProcessesVisible: Bool = true,
        pinned: PinnedPrograms = PinnedPrograms(),
        ownerTerminal: String? = nil,
        hookConfigurationStamp: String = "",
        unloadedSessions: [UnloadedSession] = [],
        viewers: [ViewerSession] = [],
        deviceLeases: [DeviceLeaseEntry] = [],
        deviceQueues: [DeviceQueueEntry] = [],
        deviceLeaseJournal: [DeviceLeaseJournalEntry] = [],
        trackers: [SnapshotTracker] = [],
        // No default: a snapshot built without the mark would take it back
        // to zero, and the window reads the files again by its every move.
        trackerWorkflowMark: Int,
        trackerDirectoryMark: Int,
        rateLimits: [LoginRateLimits] = []
    ) {
        self.capturedAt = capturedAt
        self.host = host
        self.agents = agents
        self.incidents = incidents
        self.settings = settings
        self.telegram = telegram
        self.sleep = sleep
        self.topConsumers = topConsumers
        self.systemProcessesVisible = systemProcessesVisible
        self.pinned = pinned
        self.ownerTerminal = ownerTerminal
        self.hookConfigurationStamp = hookConfigurationStamp
        self.unloadedSessions = unloadedSessions
        self.viewers = viewers
        self.deviceLeases = deviceLeases
        self.deviceQueues = deviceQueues
        self.deviceLeaseJournal = deviceLeaseJournal
        self.trackers = trackers
        self.trackerWorkflowMark = trackerWorkflowMark
        self.trackerDirectoryMark = trackerDirectoryMark
        self.rateLimits = rateLimits
    }

    /// The same snapshot with the trackers' revisions, the workflow's mark
    /// and the directory's as they are now.
    func replacingTrackers(_ trackers: [SnapshotTracker], workflowMark: Int, directoryMark: Int) -> Snapshot {
        Snapshot(
            capturedAt: capturedAt, host: host, agents: agents, incidents: incidents,
            settings: settings, telegram: telegram, sleep: sleep, topConsumers: topConsumers,
            systemProcessesVisible: systemProcessesVisible, pinned: pinned,
            ownerTerminal: ownerTerminal, hookConfigurationStamp: hookConfigurationStamp,
            unloadedSessions: unloadedSessions, viewers: viewers, deviceLeases: deviceLeases,
            deviceQueues: deviceQueues, deviceLeaseJournal: deviceLeaseJournal, trackers: trackers,
            trackerWorkflowMark: workflowMark, trackerDirectoryMark: directoryMark, rateLimits: rateLimits
        )
    }

    /// The same snapshot showing codex's limits as [codexRateLimits]; nil
    /// shows none.
    func showing(codexRateLimits: LoginRateLimits?) -> Snapshot {
        var shown = self
        shown.codexRateLimits = codexRateLimits
        return shown
    }

    /// The same snapshot with [limitCalls] to tell.
    func showing(limitCalls: [LimitCall]) -> Snapshot {
        var shown = self
        shown.limitCalls = limitCalls
        return shown
    }

    /// The same snapshot with what is wrong in the settings file.
    func showing(settingsProblems: SettingsProblems?) -> Snapshot {
        var shown = self
        shown.settingsProblems = settingsProblems
        return shown
    }

    /// The same snapshot with what there is to say of updates.
    func showing(updates: UpdatesShown?) -> Snapshot {
        var shown = self
        shown.updates = updates
        return shown
    }

    /// The same snapshot with the settings the window lives by.
    func showing(windowSettings: [String: JSONValue]?) -> Snapshot {
        var shown = self
        shown.windowSettings = windowSettings
        return shown
    }

    /// The same snapshot with the helper's numbers the window says.
    func showing(helperValues: [String: Int]?) -> Snapshot {
        var shown = self
        shown.helperValues = helperValues
        return shown
    }

    /// The same snapshot with the window's changed numbers and shortcuts.
    func showing(windowValues: [String: JSONValue]?) -> Snapshot {
        var shown = self
        shown.windowValues = windowValues
        return shown
    }

    /// The same snapshot with the asks about settings that wait.
    func showing(settingAsks: [SettingAskShown]?, more: Int?) -> Snapshot {
        var shown = self
        shown.settingAsks = settingAsks
        shown.settingAsksMore = more
        return shown
    }

    /// The same snapshot showing the load desk as [loadDesk]; nil shows none.
    func showing(loadDesk: LoadDeskState?) -> Snapshot {
        var shown = self
        shown.loadDesk = loadDesk
        return shown
    }

    /// The same snapshot with the projects' queues and what is asked of them.
    func showing(queues: [ProjectQueueState]?, proposals: [QueueProposalShown]?) -> Snapshot {
        var shown = self
        shown.queues = queues
        shown.queueProposals = proposals
        return shown
    }

    /// The same snapshot with the queues shown and not kept.
    func showing(outsideQueues: [OutsideQueueShown]?) -> Snapshot {
        var shown = self
        shown.outsideQueues = outsideQueues
        return shown
    }

    /// The same snapshot with what loads the machine; nil shows none.
    func showing(machineLoad: MachineLoad?, shutdowns: [DeviceShutdown]?) -> Snapshot {
        var shown = self
        shown.machineLoad = machineLoad
        shown.deviceShutdowns = shutdowns
        return shown
    }

    /// The same snapshot showing the owner's presence; nil shows none.
    func showing(presence: SnapshotPresence?) -> Snapshot {
        var shown = self
        shown.presence = presence
        return shown
    }

    /// The same snapshot with the rows of [holders] that wait for the review
    /// of their task marked so, and no other (`AgentSession.reviewing`), those
    /// of [unheard] its result does not reach (`AgentSession.reviewUnheard`), and
    /// each with how its [changes] grew (`AgentSession.changes`) and what it
    /// waits for in [resuming] (`AgentSession.resuming`), those asleep too.
    func marking(
        reviewing holders: Set<String>, unheard: Set<String> = [], changes: [String: Int] = [:],
        resuming: [String: ResumeMark] = [:]
    ) -> Snapshot {
        var marked = self
        marked.agents = agents.map {
            $0.marked(reviewing: holders, unheard: unheard, changes: changes, resuming: resuming)
        }
        marked.unloadedSessions = unloadedSessions.map { $0.marked(changes: changes, resuming: resuming) }
        return marked
    }

    /// The same snapshot naming [live] as the sessions the helper calls live,
    /// and [sleeping] as those asleep: none is written as no field.
    func naming(
        live: [String], sleeping: [String] = [], owed: [TrackerOwed] = [], routine: [RoutineSummary] = []
    ) -> Snapshot {
        var named = self
        named.liveSessions = live
        named.sleepingSessions = sleeping.isEmpty ? nil : sleeping
        named.trackerOwed = owed.isEmpty ? nil : owed
        named.routineTasks = routine.isEmpty ? nil : routine
        return named
    }

    private enum CodingKeys: String, CodingKey {
        case capturedAt
        case host
        case agents
        case incidents
        case settings
        case telegram
        case sleep
        case topConsumers
        case systemProcessesVisible
        case pinned
        case ownerTerminal
        case hookConfigurationStamp
        case unloadedSessions
        case viewers
        case deviceLeases
        case deviceQueues
        case deviceLeaseJournal
        case trackers
        case trackerWorkflowMark
        case trackerDirectoryMark
        case liveSessions
        case sleepingSessions
        case trackerOwed
        // The wire's name until the protocol's step of task 393.
        case routineTasks

        case rateLimits
        case codexRateLimits
        case limitCalls
        case settingsProblems
        case updates
        case windowSettings
        case helperValues
        case windowValues
        case settingAsks
        case settingAsksMore
        case loadDesk
        case queues
        case queueProposals
        case outsideQueues
        case presence
        case machineLoad
        case deviceShutdowns
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        capturedAt = try container.decode(Date.self, forKey: .capturedAt)
        host = try container.decode(HostSample.self, forKey: .host)
        agents = try container.decode([AgentSession].self, forKey: .agents)
        incidents = try container.decode([Incident].self, forKey: .incidents)
        settings = try container.decode(Settings.self, forKey: .settings)
        telegram = try container.decodeIfPresent(TelegramChannelState.self, forKey: .telegram)
            ?? TelegramChannelState()
        // Absent is a helper that predates the lid, and one of those holds nothing.
        sleep = try container.decodeIfPresent(SleepState.self, forKey: .sleep) ?? .notHolding
        topConsumers = try container.decodeIfPresent([TopConsumer].self, forKey: .topConsumers)
            ?? []
        // Absent means an older helper that never looked, and the honest reading of
        // "never looked" is the same as "could not look".
        systemProcessesVisible = try container.decodeIfPresent(
            Bool.self,
            forKey: .systemProcessesVisible
        ) ?? false
        // Absent means a helper that knew no pins, which is the same picture as
        // an owner who has none.
        pinned = try container.decodeIfPresent(
            PinnedPrograms.self,
            forKey: .pinned
        ) ?? PinnedPrograms()
        // Absent means a helper that never watched where the owner was sitting,
        // and the honest reading of that is «nowhere this build can tell».
        ownerTerminal = try container.decodeIfPresent(String.self, forKey: .ownerTerminal)
        // Absent means a helper that never watched the configurations, and a
        // stamp that never moves leaves the panel asking exactly as often as it
        // asked before there was one.
        hookConfigurationStamp = try container.decodeIfPresent(
            String.self,
            forKey: .hookConfigurationStamp
        ) ?? ""
        unloadedSessions = try container.decodeIfPresent(
            [UnloadedSession].self,
            forKey: .unloadedSessions
        ) ?? []
        viewers = try container.decodeIfPresent([ViewerSession].self, forKey: .viewers) ?? []
        deviceLeases = try container.decodeIfPresent(
            [DeviceLeaseEntry].self,
            forKey: .deviceLeases
        ) ?? []
        deviceQueues = try container.decodeIfPresent([DeviceQueueEntry].self, forKey: .deviceQueues) ?? []
        deviceLeaseJournal = try container.decodeIfPresent(
            [DeviceLeaseJournalEntry].self,
            forKey: .deviceLeaseJournal
        ) ?? []
        trackers = try container.decodeIfPresent([SnapshotTracker].self, forKey: .trackers) ?? []
        trackerWorkflowMark = try container.decodeIfPresent(Int.self, forKey: .trackerWorkflowMark) ?? 0
        trackerDirectoryMark = try container.decodeIfPresent(Int.self, forKey: .trackerDirectoryMark) ?? 0
        liveSessions = try container.decodeIfPresent([String].self, forKey: .liveSessions)
        sleepingSessions = try container.decodeIfPresent([String].self, forKey: .sleepingSessions)
        trackerOwed = try container.decodeIfPresent([TrackerOwed].self, forKey: .trackerOwed)
        routineTasks = try container.decodeIfPresent([RoutineSummary].self, forKey: .routineTasks)

        rateLimits = try container.decodeIfPresent([LoginRateLimits].self, forKey: .rateLimits) ?? []
        codexRateLimits = try container.decodeIfPresent(LoginRateLimits.self, forKey: .codexRateLimits)
        limitCalls = try container.decodeIfPresent([LimitCall].self, forKey: .limitCalls) ?? []
        settingsProblems = try? container.decodeIfPresent(SettingsProblems.self, forKey: .settingsProblems)
        updates = try? container.decodeIfPresent(UpdatesShown.self, forKey: .updates)
        windowSettings = try? container.decodeIfPresent([String: JSONValue].self, forKey: .windowSettings)
        helperValues = try? container.decodeIfPresent([String: Int].self, forKey: .helperValues)
        windowValues = try? container.decodeIfPresent([String: JSONValue].self, forKey: .windowValues)
        settingAsks = try? container.decodeIfPresent([SettingAskShown].self, forKey: .settingAsks)
        settingAsksMore = try? container.decodeIfPresent(Int.self, forKey: .settingAsksMore)
        loadDesk = try container.decodeIfPresent(LoadDeskState.self, forKey: .loadDesk)
        queues = try? container.decodeIfPresent([ProjectQueueState].self, forKey: .queues)
        queueProposals = try? container.decodeIfPresent([QueueProposalShown].self, forKey: .queueProposals)
        outsideQueues = try? container.decodeIfPresent([OutsideQueueShown].self, forKey: .outsideQueues)
        presence = try? container.decodeIfPresent(SnapshotPresence.self, forKey: .presence)
        machineLoad = try? container.decodeIfPresent(MachineLoad.self, forKey: .machineLoad)
        deviceShutdowns = try? container.decodeIfPresent([DeviceShutdown].self, forKey: .deviceShutdowns)
    }
}

/// The owner's presence as the snapshot shows it (task 152): away or not,
/// the first reason, since when, and why the gate is shut — `owner here`,
/// `on battery`, `hot` — nil when it is open.
struct SnapshotPresence: Codable, Equatable, Sendable {
    let away: Bool
    let why: PresenceWhy?
    let since: Date
    let hold: AwayHold?
}

/// A holder asleep the window is to wake (task 277): `holder` as a task's
/// header names it, the grey row's job or thread to bring back and its
/// folder as the row spells it, and `serial`, the moment in microseconds the
/// newest note that wakes it was left: it grows with every such note, and
/// the window wakes a holder once a serial.
struct TrackerOwed: Codable, Equatable, Sendable {
    let holder: String
    let serial: Int
    let jobId: String?
    let threadId: String?
    let cwd: String?
}

/// A project tracker the helper reads, by the main checkout's path, and its
/// revision: it grows with every write and with every edit read from disk.
struct SnapshotTracker: Codable, Equatable, Sendable {
    let project: String
    /// Nil for a tracker the window did not ask about, which the snapshot
    /// carries for [movedRoutines] alone (task 426).
    let revision: Int?
    /// The routines of a number this helper moved apart (task 426), each
    /// number as text to its key: the window moves its tabs and drafts of
    /// them to the key. Kept by this helper's process alone; left out while
    /// empty.
    var movedRoutines: [String: String]? = nil
    /// Grows when a task of it has a new boundary of its work (task 452);
    /// left out before the first.
    var changes: Int? = nil
    /// Moves when the helper holds a new word for a session of it
    /// (`holdSessionWord`): born of no change of the tracker's, it moves no
    /// revision, and the window reads the list again by this (task 530).
    /// Left out before the first.
    var words: Int? = nil
}

/// One record of the lease journal as the panel draws it: on which phone,
/// when, the bridge's phrase for the command, the app id or none, and the
/// session that ran it, named as a lease holder is.
struct DeviceLeaseJournalEntry: Codable, Equatable, Sendable {
    /// The phone's key, as in `DeviceLeaseEntry`.
    let device: String
    let platform: DevicePlatform
    let at: Date
    let what: String
    /// Null rather than absent when the bridge read no app id, so a reader
    /// sees the field either way.
    let app: String?
    var holder: LeaseHolderView

    private enum CodingKeys: String, CodingKey {
        case device, platform, at, what, app, holder
    }

    init(
        device: String, platform: DevicePlatform, at: Date, what: String,
        app: String?, holder: LeaseHolderView
    ) {
        self.device = device
        self.platform = platform
        self.at = at
        self.what = what
        self.app = app
        self.holder = holder
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(device, forKey: .device)
        try container.encode(platform, forKey: .platform)
        try container.encode(at, forKey: .at)
        try container.encode(what, forKey: .what)
        try container.encode(app, forKey: .app)
        try container.encode(holder, forKey: .holder)
    }
}

/// A phone lease as the panel draws it: the phone, who holds it until when,
/// the applications the holder declared, and the queue behind it in order.
struct DeviceLeaseEntry: Codable, Equatable, Sendable {
    /// The phone's own identity — `ro.serialno` or the UDID — which is how the
    /// devices block names its rows too.
    let device: String
    /// The name the phone went by when the helper last listed it — the
    /// simulator's «HisBible bench», the iPhone's own name, the model — and
    /// nothing before the helper has listed it. Absent from a helper older
    /// than 2026-11-18.
    var title: String? = nil
    let platform: DevicePlatform
    var holder: LeaseHolderView
    let until: Date
    /// When this lease began: the window names the lease it asked the owner
    /// about by it (task 606). Its renewals keep it, and so does the holder's
    /// new id. Absent from a helper before that task.
    var takenAt: Date? = nil
    let apps: [String]
    var waiting: [LeaseWaiterEntry]
    /// The owner's hand-over of this lease, while one is under way.
    var handover: LeaseHandoverEntry? = nil
    /// True while the phone was given to the session from the queue and it
    /// has not taken it yet: it is to be told (task 468). Nothing for any
    /// other lease, and from a helper before that task.
    var claim: Bool? = nil
}

/// A hand-over the owner started: to whom the phone goes, and by when the
/// holder is to have finished.
struct LeaseHandoverEntry: Codable, Equatable, Sendable {
    let to: HandoverTarget
    let until: Date
}

/// One place in the queue for a phone, and how long its holder will wait.
struct LeaseWaiterEntry: Codable, Equatable, Sendable {
    var holder: LeaseHolderView
    let until: Date
    /// The devices any one of which will do for it, by the names the panel
    /// shows, this one among them. Nothing for one that waits for this device
    /// alone, and from a helper before task 549.
    var among: [String]? = nil
}

/// A device nobody holds and nobody can use now, with the queue for it.
struct DeviceQueueEntry: Codable, Equatable, Sendable {
    /// `device`, `title` and `platform` as in `DeviceLeaseEntry`.
    let device: String
    var title: String? = nil
    let platform: DevicePlatform
    /// A simulator or an emulator of this machine that does not run; else a
    /// phone that is not connected.
    let off: Bool
    var waiting: [LeaseWaiterEntry]
}

/// A lease holder as the panel and an agent read it.
///
/// A session is named by what the snapshot already shows of it — its row,
/// its name, its folder — found by the session id the lease was taken under.
/// None of them is there for a session the helper no longer sees, and `live`
/// says so: such a lease still stands until it runs out, but nobody is using
/// the phone. One that waits for a phone asleep is live here, in its grey row
/// (`LeaseHolderNamer.waiting`).
struct LeaseHolderView: Codable, Equatable, Sendable {
    /// `session` or `owner`.
    let kind: String
    let vendor: AgentVendor?
    var name: String?
    /// As the snapshot writes folders: `~/…` under the home folder.
    var cwd: String?
    /// The row of the session in this snapshot's `agents`, or, of one that
    /// waits asleep, in its `unloaded_sessions`.
    var rowId: String?
    /// Absent for the owner, who is always there.
    let live: Bool?

    static let owner = LeaseHolderView(
        kind: "owner", vendor: nil, name: nil, cwd: nil, rowId: nil, live: nil
    )
}
