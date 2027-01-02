#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

protocol LiveIPCServing: Sendable {
    func start() async throws
    func stop() async throws
}

extension UnixSocketServer: LiveIPCServing {}

enum LiveHelperDaemonError: Error, Equatable, LocalizedError, Sendable {
    case stageUnavailable
    /// The caller is under an agent the last cycle did not see, a session
    /// started a moment ago (`CallerSession.Place.unsettled`). Said to the
    /// agent as the stage is, ask again in a moment, and to the MCP server
    /// as a session not placed yet (`describeCaller`).
    case sessionUnsettled
    /// The settings file is there but is not something to read: not a regular file,
    /// or larger than any settings file should be. This used to raise the stage
    /// error, which said a runtime stage had failed to come up.
    case settingsUnreadable
    /// A write that would make a settings file larger than the helper reads
    /// back. Refused before it is written: written, the next start would read
    /// nothing and fall back to defaults for every choice the owner made.
    case settingsTooLarge
    case telegramTokenMissing
    case telegramTransitionFailed
    /// A caller inside one of the owner's agent sessions tried to loosen a lock
    /// the owner keeps on agents: the run policy, captures, or monitoring
    /// itself; or sent a route of the window's alone (`requireWindow`).
    case ownerOnlySetting
    /// A folder of settings the helper has seen no session of the owner's
    /// run with, or one that is gone (`AgentFolderBook`).
    case unknownHookFolder

    var errorDescription: String? {
        switch self {
        case .stageUnavailable, .sessionUnsettled: "runtime_stage_unavailable"
        case .settingsUnreadable: "settings_unreadable"
        case .settingsTooLarge: "settings_too_large"
        case .telegramTokenMissing: "telegram_token_missing"
        case .telegramTransitionFailed: "telegram_transition_failed"
        case .ownerOnlySetting: "owner_only_setting"
        case .unknownHookFolder: "unknown_hook_folder"
        }
    }
}

/// The journal named this error by its type alone, so a refused route recorded
/// `LiveHelperDaemonError` and left the reader no wiser than the panel did. The
/// code is already a safe short form; it serves both.
extension LiveHelperDaemonError: DiagnosticallyNameable {
    var diagnosticReason: String { routeFailureCode }
}

extension LiveHelperDaemonError: HelperRouteFailure {
    var routeFailureCode: String { errorDescription ?? "request_failed" }

    /// Fixed sentences. Nothing here is built from a request, which is the whole
    /// reason these are allowed past the sanitising the router does otherwise.
    var routeFailureMessage: String {
        switch self {
        case .stageUnavailable:
            "The saqlume helper is still starting. Try that again in a moment."
        case .sessionUnsettled:
            "The saqlume helper has not yet looked at this session, which started a moment ago. "
                + "Try that again in a moment."
        case .settingsUnreadable:
            "saqlume could not read its settings file."
        case .settingsTooLarge:
            "saqlume's settings would no longer fit in their file."
        case .telegramTokenMissing:
            "saqlume needs a Telegram bot token first. The owner saves it in saqlume's Settings, Telegram."
        case .telegramTransitionFailed:
            "saqlume could not change the Telegram channel."
        case .ownerOnlySetting:
            "Only the owner can change this setting in saqlume's settings."
        case .unknownHookFolder:
            "saqlume knows no such folder of settings, or it is gone from the disk."
        }
    }
}

extension AgentSectionRefusal: HelperRouteFailure, DiagnosticallyNameable {
    var routeFailureCode: String {
        switch self {
        case .unknownSection: "agent_section_unknown"
        case .anotherFolder: "agent_section_in_another_folder"
        case .unknownSession: "agent_session_unknown"
        case .full: "agent_sections_full"
        }
    }

    /// Fixed sentences, for the reason the ones above are.
    var routeFailureMessage: String {
        switch self {
        case .unknownSection:
            "That section is no longer there."
        case .anotherFolder:
            "That section belongs to another folder than the session."
        case .unknownSession:
            "That session is no longer there."
        case .full:
            "There are as many sections as saqlume keeps."
        }
    }

    var diagnosticReason: String { routeFailureCode }
}

struct LiveHelperDaemonDependencies: @unchecked Sendable {
    typealias Sleep = @Sendable (TimeInterval) async throws -> Void
    typealias TelegramSessionFactory = @Sendable (String) throws -> any LiveTelegramRuntimeSession
    typealias IPCServerFactory = @Sendable (URL, RequestRouter) -> any LiveIPCServing

    let databaseRecovery: DatabaseRecovery
    let hostSample: @Sendable () throws -> HostSample
    let processProvider: any ProcessProviding
    /// What the machine is running beyond our own user. Named here rather than
    /// defaulted inside the sampler so a case does not read the process table of
    /// whoever runs the tests.
    let systemProcesses: any SystemProcessListing

    /// How a process says what it was started as. Named here rather than
    /// defaulted inside the sampler because reading it touches every process a
    /// case invented, and because the name the owner reads comes from it.
    let processInvocations: any EphemeralArgumentReading
    /// Given the helper's own directory, where what the tracker keeps between
    /// runs lives.
    let makeSessionTracker: @Sendable (URL) -> SessionTracker

    /// The background conversations Claude Code keeps, read from its own jobs
    /// directory. Named here for the reason the tracker's readers are: a case
    /// must not read the jobs of whoever runs it.
    let claudeJobs: any ClaudeJobReading

    /// What codex says of the threads the panel remembers, for their grey rows
    /// once its server let them go. Named here for the same reason.
    let codexThreads: any CodexThreadFactsReading

    /// The agents' session files, read for a question an agent asks rather
    /// than for a cycle: whose session the caller is cannot wait for the next
    /// one when a background job has just been claimed (`describeCaller`).
    let sessionFiles: any AgentSessionMetadataReading

    /// The commands the owner ran in a session's console with `!`, read from
    /// the agent's file of its conversation for History. Named here for the
    /// reason the jobs are: a case must not read the conversations of whoever
    /// runs it.
    let ownerCommands: any OwnerShellCommandReading

    /// The errors codex turns ended on, read from the files of its threads
    /// for History (`takeCodexTurnFailures`). Named here for the reason the
    /// jobs are: a case must not read the conversations of whoever runs it.
    let codexTurnFailures: any CodexTurnFailureReading

    /// The ends of the owner's `/compact` in Claude Code's sessions, read
    /// from their conversations' files for a compaction no hook ends
    /// (`takeCompactionEnds`). Named here for the reason the jobs are: a
    /// case must not read the conversations of whoever runs it.
    let compactionEnds: any CompactionEndReading

    /// codex's counts of tokens and limits, read by the cycle from the files
    /// of its threads (`takeCodexTokenCounts`). Named here for the reason the
    /// jobs are: a case must not read the conversations of whoever runs it.
    let codexTokenCounts: any CodexTokenCountReading

    /// When each Claude Code conversation's file was last written, for the
    /// contexts read back at the start (`SessionContextBook.forget(outrunBy:)`).
    /// Named here for the reason the jobs are.
    let conversationWrites: any ConversationWritesReading

    /// The app's binary, by which a caller is known as the window: the only
    /// caller the owner's locks let through, by the owner's choice of
    /// 2026-10-20 («Только окно»). Nothing when it could not be read, and then
    /// no caller the kernel names passes them.
    let windowExecutable: String?

    /// The prompts macOS shows in the app's name, read from the system log
    /// (`PrivacyPrompt`). Named here so that no case reads the log of the
    /// machine running it.
    let privacyPrompts: any PrivacyPromptSource

    /// The app's bundle id, the name such a prompt gives: the window's, read
    /// from the bundle the helper ships in.
    let appIdentifier: String?

    /// A process's whole command line, for the banner about such a prompt.
    /// Named for the same reason: a case invents its pids.
    let commandLines: any CommandLineReading
    let makeSleepController: @Sendable () -> any SleepControlling

    /// How hot the Mac is, asked afresh each time sleep is decided.
    ///
    /// Its own dependency rather than a read of the last host sample: sleep is
    /// decided on cycles where sampling failed too, and a safety valve fed a
    /// stale reading is not a safety valve.
    let thermalLevel: @Sendable () -> ThermalLevel

    /// What the battery says, asked afresh for the same reason.
    let batteryReading: @Sendable () -> BatteryReading?

    /// Whether a battery is there whose charge could not be read (task 113).
    let batteryUnreadable: @Sendable () -> Bool

    /// Whether Low Power Mode is on. Its own reading rather than part of the
    /// battery's: a Mac without a battery has the mode too.
    let lowPowerMode: @Sendable () -> Bool?

    /// The computer whose cores and memory bound the settings.
    let settingHost: SettingHost

    /// Whether the lid is shut, which is what the time limit is spent on.
    let clamshellState: any ClamshellStateReading

    /// Whether names still resolve. Read afresh each cycle for the reason the
    /// thermal state is: a rule fed a stale reading is not a rule.
    let lidDisplayReading: @Sendable () -> LidDisplayState?
    let nameService: any NameServiceReading
    /// The machine's pseudo-terminals, read afresh each cycle. Named here so
    /// that no case counts the terminals of the machine running it.
    let ptyPool: @Sendable () -> PtyPool?
    /// What files a process has open, for the census of who holds the
    /// pseudo-terminals. Named for the same reason: a case invents its pids,
    /// and the kernel would answer about whatever really holds them.
    let openFiles: PtyHolderCensus.OpenFiles
    let clamshellFacts: any ClamshellFactsReading
    /// Whether the owner is at the Mac (task 152); nil reads nobody away,
    /// and no run for while the owner is away ever goes.
    let presenceFacts: (any PresenceFactsReading)?
    /// Stops the turns of codex threads on codex's shared server (task 321);
    /// nil where no one may speak to the codex of this Mac, as in a case.
    let codexTurns: (any CodexTurnStopping)?
    let embeddedHookURL: URL?
    /// The folder of the help on Saqlume (`HelpBook`); nil where none was
    /// built in, as in a helper run from the package's own build.
    let helpFolder: @Sendable () -> URL?
    let hookEditor: any HookConfigurationEditing
    /// Which folders of settings of their own are the owner's to hear of, by
    /// the helper's data: a case's own lie in a temporary one.
    let agentFolderRules: @Sendable (URL) -> AgentFolderRules
    let hookPrewarm: StableHookManager.Prewarm
    /// Only the account's own installation may configure agents automatically.
    /// Test compositions must opt in with an editor for their temporary home.
    let installsHooksOnFirstLaunch: Bool
    /// How long the bridge in the bundle must lie unchanged before a running
    /// helper publishes it: a build writes the file and signs it a moment
    /// later, and a file read in between is not one to hand to the agents.
    let bridgeSettleDelay: Duration
    /// How long an event of the tracker that a change's answer gave the
    /// window, or the note of the owner's words it types, waits for the
    /// window's word that it went into the holder's console
    /// (`tracker_events_seen`) or did not (`tracker_events_missed`) before
    /// the helper tells it itself, as a note the session takes on its next
    /// call. Thirty seconds: the window waits for a ready console up to ten
    /// and the console for its prompt up to ten more, then sends Enter; a
    /// slow typing that went is not to be heard twice (tasks 178 and 180).
    /// Zero tells events at once, gives the window no events to print, and
    /// holds no word.
    let trackerEventPatience: Duration
    /// Whether a project's tracker watch hears macOS's folder events, and
    /// how often it looks at the folder besides ([TrackerWatch]); the
    /// watch's own defaults unless a case says otherwise. A case's helper
    /// looks often and hears nothing: `fseventsd` is one for the whole Mac,
    /// and beside other builds an event came after a case had stopped
    /// waiting (task 253).
    let trackerWatchEvents: Bool
    let trackerWatchEvery: TimeInterval?
    let credentialStore: any TelegramCredentialStore
    let makeTelegramSession: TelegramSessionFactory?
    let makeIPCServer: IPCServerFactory
    /// How a confirmed stop reaches the processes it was granted. Named here
    /// rather than defaulted inside the coordinator so an end-to-end case can
    /// drive a real stop without signalling whatever holds those PIDs on the
    /// machine running the tests.
    let stopSignals: any StopSignalSending
    let stopSleeper: any StopSleeping
    /// How a stop learns which process group a PID belongs to. Named for the same
    /// reason as the sender: a case that drives a stop over processes it invented
    /// must not ask the kernel about PIDs it does not own.
    let stopProcessGroup: @Sendable (Int32) -> StopProcessGroupResult
    /// The files of the load desk's places: the file queue's by default
    /// (`/tmp/check-slots-<uid>`). Named here so that no case looks at the
    /// queue of the machine running it, where a real check may hold a file.
    let loadPlaceFiles: any LoadPlaceFiles
    /// The folder the places of the projects' queues are under (task 543).
    let queuePlacesRoot: String
    /// The processor times of the members of heavy runs and the desk's
    /// holders (task 150): the kernel's by default. Named here so that no
    /// case asks the kernel about its made-up processes.
    let runTimes: any RunTimeReading
    /// The files a process has open, by vnode: whether a run of the file
    /// queue holds a place's file (task 150).
    let openFileIDs: any OpenFileIDReading
    /// The loopback sockets a process has: which build daemon works for which
    /// run (task 338).
    let localConnections: any LocalConnectionReading
    /// What the trees of paused runs are read and signalled with (task 152).
    let runHands: RunHands
    let clock: @Sendable () -> Date
    /// The machine's zone now: a tracker's desk writes its feed's times in
    /// it with their offset, and reads a time written without one in the
    /// zone it had when the desk was made (task 163). Named here so a case
    /// can give another zone than the machine's.
    let timeZone: @Sendable () -> TimeZone

    /// When the running helper was built. Named here rather than read where it is
    /// used so a case can say what it is instead of reporting the moment the test
    /// binary was linked.
    let builtAt: @Sendable () -> Date?
    let monotonicClock: @Sendable () -> TimeInterval
    /// What the machine says its owner reads, for the setting that defers to it.
    /// Named here for the same reason the clock is: a case that read the real
    /// preference would go one language here and another on the runner.
    let preferredLanguages: any PreferredLanguageProviding
    let samplingSleep: Sleep
    let retentionSleep: Sleep

    /// Whom the helper asks about new releases of itself (task 520).
    let releases: ReleaseSource

    /// How long a sampling cycle may take before the journal names it: as
    /// long as a slow route's, `UnixSocketServer.defaultSlowRouteThreshold`.
    /// An ordinary cycle takes well under a second.
    let slowCycleThreshold: Duration

    /// How long the sampling loop may go between two turns before
    /// `helper_stalled` says the helper stood still. See `noteLoopTurn()`.
    let helperStallThreshold: TimeInterval

    /// What the reviews' programs start by (task 390): nil, the periodic
    /// commands' runner under a root of its own. Named here so a case runs
    /// no reviewer of the machine's.
    let reviewCommands: (any ReviewCommandPort)?

    /// Who asks the programs for their logins' limits (task 385): nil, the
    /// machine's `LimitsProbe`. Named here so a case starts neither.
    let limitsProbe: (any LimitsAsking)?
    /// Whether an agent's server answers (task 642).
    let resumeServers: any ResumeServerAsking
    /// Claude Code's notes of the limit in the conversations (task 666).
    let claudeLimitNotes: any ClaudeLimitNoteReading

    /// Whether the window starts commands as itself: the Mac's does, Linux's
    /// does not (task 111). Named here so a case of the run routes checks
    /// the same on both.
    let windowStartsRuns: Bool

    /// Whether the owner picks every picture of the screen or of another
    /// app's window in the desktop's own dialog: Linux's portal asks him
    /// under «always allow» too (task 112), the Mac takes it at once.
    let ownerChoosesCaptures: Bool

    /// How the devices block reaches the adb server, and how a server is raised
    /// when the owner presses for one. Named here rather than built where they
    /// are used so a case does not talk to whatever adb server the machine
    /// running the tests happens to have — and so nothing in a test can start
    /// one.
    let adbActions: AdbActions
    let adbLauncher: AdbServerLauncher

    /// The AVDs on disk and the emulators' windows, beside what adb lists.
    /// Named here so a case reads neither the Mac's AVD folder nor its process
    /// table — the fixture hands in `VirtualDevices.none`.
    let virtualDevices: VirtualDevices

    /// How the same block reaches `usbmuxd` for the iOS half of its list. Named
    /// here for the reason the adb pair is: a case must talk to a socket of its
    /// own rather than to whatever is plugged into the machine running it.
    let iosActions: IosActions

    /// How the same block asks Xcode whether a phone can be debugged. Named
    /// here so that no case asks the CoreDevice of the machine running it —
    /// the fixture hands in `CoreDeviceActions.absent`, a Mac without Xcode.
    let coreDevice: CoreDeviceActions
    /// Turns off a simulator or an emulator (task 606).
    let deviceShutter: DeviceShutter

    init(
        databaseRecovery: DatabaseRecovery = DatabaseRecovery(),
        hostSample: (@Sendable () throws -> HostSample)? = nil,
        processProvider: any ProcessProviding = LibprocProcessProvider(),
        systemProcesses: any SystemProcessListing = SystemServices.systemProcessListing(),
        processInvocations: any EphemeralArgumentReading = DarwinEphemeralArgumentReader(),
        makeSessionTracker: @escaping @Sendable (URL) -> SessionTracker = { baseDirectory in
            // The reader is named here rather than defaulted inside the tracker:
            // a test that builds a tracker must not end up reading the home
            // directory of whoever runs it.
            SessionTracker(
                // What the agents' executables were signed by, kept between runs:
                // hashing them again after every restart left the sessions
                // asleep in the panel for minutes (2026-11-06).
                recognizer: AgentRecognizer(
                    trust: SystemServices.executableTrust(
                        rememberingIn: LiveHelperDaemon.signaturesURL(in: baseDirectory))
                ),
                metadataReader: SettingsFolderReaders(usual: AgentSessionMetadataReaders([
                    DarwinAgentSessionMetadataReader(),
                    // Second, and it only ever answers about codex: the first one
                    // owns Claude Code and is the cheaper of the two — it reads a
                    // file by name, this one lists a process's descriptors.
                    CodexSessionNameReader(),
                    // Third, and it only ever answers about agy, whose session
                    // publishes nothing but the lock it holds open.
                    AgyConversationReader(),
                ])),
                // Named here for the same reason, and it is the same home: the
                // model a session did not put on its command line is the one its
                // vendor's settings name.
                configuredModels: ConfiguredModelReader(),
                // And the same home again: which conversation each viewer of
                // Claude Code's supervisor shows is in its daemon's own files.
                viewers: DarwinClaudeViewerReader(),
                // And again: a background job's own word about a turn its
                // session file no longer writes about.
                jobs: DarwinClaudeJobReader(),
                // The app's binary, the parent of every console the app opens.
                consoleApplication: consoleApplicationExecutable())
        },
        claudeJobs: any ClaudeJobReading = DarwinClaudeJobReader(),
        codexThreads: any CodexThreadFactsReading = DarwinCodexThreadFacts(),
        sessionFiles: any AgentSessionMetadataReading = SettingsFolderReaders(
            usual: DarwinAgentSessionMetadataReader()),
        ownerCommands: any OwnerShellCommandReading = DarwinOwnerShellCommands(),
        codexTurnFailures: any CodexTurnFailureReading = DarwinCodexTurnFailures(),
        compactionEnds: any CompactionEndReading = DarwinCompactionEnds(),
        codexTokenCounts: any CodexTokenCountReading = DarwinCodexTokenCounts(),
        conversationWrites: any ConversationWritesReading = DarwinConversationWrites(),
        windowExecutable: String? = consoleApplicationExecutable(),
        privacyPrompts: any PrivacyPromptSource = SystemServices.privacyPrompts(),
        appIdentifier: String? = consoleApplicationIdentifier(),
        commandLines: any CommandLineReading = DarwinCommandLineReader(),
        // No default, for the same reason `credentialStore` has none: only a
        // caller that knows which installation this is may answer, because the
        // closed-lid flag belongs to the machine rather than to an installation
        // and a copy of the helper must not touch it. A default here would be a
        // default answer to that question, and the caller who accepted it would
        // be the one that put the Mac to sleep. See `HelperInstallation`.
        makeSleepController: @escaping @Sendable () -> any SleepControlling,
        thermalLevel: @escaping @Sendable () -> ThermalLevel = {
            SystemServices.thermalLevel()
        },
        batteryReading: @escaping @Sendable () -> BatteryReading? = {
            SystemServices.battery()
        },
        batteryUnreadable: @escaping @Sendable () -> Bool = {
            SystemServices.batteryUnreadable()
        },
        lowPowerMode: @escaping @Sendable () -> Bool? = {
            SystemServices.lowPowerMode()
        },
        settingHost: SettingHost = .current,
        clamshellState: any ClamshellStateReading = SystemServices.clamshellState(),
        lidDisplayReading: @escaping @Sendable () -> LidDisplayState? = { LidDisplayMonitor().read() },
        nameService: any NameServiceReading = SystemServices.nameService(),
        ptyPool: @escaping @Sendable () -> PtyPool? = { PtyPoolGauge.system().read() },
        openFiles: @escaping PtyHolderCensus.OpenFiles = CodexSessionNameReader.livePaths,
        clamshellFacts: any ClamshellFactsReading = SystemServices.clamshellFacts(),
        presenceFacts: (any PresenceFactsReading)? = nil,
        codexTurns: (any CodexTurnStopping)? = nil,
        embeddedHookURL: URL? = nil,
        helpFolder: @escaping @Sendable () -> URL? = { consoleApplicationHelpFolder() },
        hookEditor: any HookConfigurationEditing = HookConfigurationEditor(),
        agentFolderRules: @escaping @Sendable (URL) -> AgentFolderRules = { AgentFolderRules(data: $0) },
        hookPrewarm: @escaping StableHookManager.Prewarm = {
            try StableHookManager.runSilentPrewarm($0)
        },
        installsHooksOnFirstLaunch: Bool,
        bridgeSettleDelay: Duration = .seconds(10),
        trackerEventPatience: Duration = .seconds(30),
        trackerWatchEvents: Bool = true,
        trackerWatchEvery: TimeInterval? = TrackerWatch.backstopEvery,
        // No default on purpose. Only a caller that knows which installation this
        // is can say whose secrets these are, and the compiler now makes it say so.
        credentialStore: any TelegramCredentialStore,
        makeTelegramSession: TelegramSessionFactory? = nil,
        makeIPCServer: @escaping IPCServerFactory = { socketURL, router in
            UnixSocketServer(socketURL: socketURL, router: router)
        },
        stopSignals: any StopSignalSending = DarwinSignalSender(),
        stopSleeper: any StopSleeping = MonotonicStopSleeper(),
        stopProcessGroup: @escaping @Sendable (Int32) -> StopProcessGroupResult = { pid in
            errno = 0
            let groupID = getpgid(pid)
            return StopProcessGroupResult(groupID: groupID, errorCode: errno)
        },
        loadPlaceFiles: any LoadPlaceFiles = DirectoryLoadPlaceFiles(),
        queuePlacesRoot: String = QueuePlaceFiles.defaultRoot,
        runTimes: any RunTimeReading = SystemServices.runTimes(),
        openFileIDs: any OpenFileIDReading = SystemServices.openFileIDs(),
        localConnections: any LocalConnectionReading = SystemServices.localConnections(),
        runHands: RunHands = .live,
        clock: @escaping @Sendable () -> Date = Date.init,
        timeZone: @escaping @Sendable () -> TimeZone = {
            // The system's zone is kept from its first asking: a change of
            // the Mac's zone would not reach a helper running on.
            NSTimeZone.resetSystemTimeZone()
            return TimeZone.current
        },
        builtAt: @escaping @Sendable () -> Date? = { runningExecutableBuildMoment() },
        monotonicClock: @escaping @Sendable () -> TimeInterval = {
            ProcessInfo.processInfo.systemUptime
        },
        preferredLanguages: any PreferredLanguageProviding = DarwinPreferredLanguages(),
        adbActions: AdbActions = AdbActions(localNetworks: IPv4Network.local),
        adbLauncher: AdbServerLauncher = AdbServerLauncher(),
        virtualDevices: VirtualDevices = .live,
        iosActions: IosActions = IosActions(),
        coreDevice: CoreDeviceActions = CoreDeviceActions(),
        deviceShutter: DeviceShutter? = nil,
        samplingSleep: @escaping Sleep = LiveHelperDaemonDependencies.defaultSleep,
        retentionSleep: @escaping Sleep = LiveHelperDaemonDependencies.defaultSleep,
        releases: ReleaseSource = .live,
        slowCycleThreshold: Duration = UnixSocketServer.defaultSlowRouteThreshold,
        helperStallThreshold: TimeInterval = LiveHelperDaemon.longestTurnNotWorthTelling,
        reviewCommands: (any ReviewCommandPort)? = nil,
        limitsProbe: (any LimitsAsking)? = nil,
        resumeServers: any ResumeServerAsking = ResumeServerProbe(),
        claudeLimitNotes: any ClaudeLimitNoteReading = DarwinClaudeLimitNotes(),
        windowStartsRuns: Bool = !LiveHelperDaemon.isLinux,
        ownerChoosesCaptures: Bool = LiveHelperDaemon.isLinux
    ) {
        self.databaseRecovery = databaseRecovery
        self.hostSample = hostSample ?? SystemServices.hostSample()
        self.processProvider = processProvider
        self.systemProcesses = systemProcesses
        self.processInvocations = processInvocations
        self.makeSessionTracker = makeSessionTracker
        self.claudeJobs = claudeJobs
        self.codexThreads = codexThreads
        self.sessionFiles = sessionFiles
        self.ownerCommands = ownerCommands
        self.codexTurnFailures = codexTurnFailures
        self.compactionEnds = compactionEnds
        self.codexTokenCounts = codexTokenCounts
        self.conversationWrites = conversationWrites
        self.windowExecutable = windowExecutable
        self.privacyPrompts = privacyPrompts
        self.appIdentifier = appIdentifier
        self.commandLines = commandLines
        self.makeSleepController = makeSleepController
        self.thermalLevel = thermalLevel
        self.batteryReading = batteryReading
        self.batteryUnreadable = batteryUnreadable
        self.lowPowerMode = lowPowerMode
        self.settingHost = settingHost
        self.clamshellState = clamshellState
        self.lidDisplayReading = lidDisplayReading
        self.nameService = nameService
        self.ptyPool = ptyPool
        self.openFiles = openFiles
        self.clamshellFacts = clamshellFacts
        self.presenceFacts = presenceFacts
        self.codexTurns = codexTurns
        self.embeddedHookURL = embeddedHookURL
        self.helpFolder = helpFolder
        self.hookEditor = hookEditor
        self.agentFolderRules = agentFolderRules
        self.hookPrewarm = hookPrewarm
        self.installsHooksOnFirstLaunch = installsHooksOnFirstLaunch
        self.bridgeSettleDelay = bridgeSettleDelay
        self.trackerEventPatience = trackerEventPatience
        self.trackerWatchEvents = trackerWatchEvents
        self.trackerWatchEvery = trackerWatchEvery
        self.credentialStore = credentialStore
        self.makeTelegramSession = makeTelegramSession
        self.makeIPCServer = makeIPCServer
        self.stopSignals = stopSignals
        self.stopSleeper = stopSleeper
        self.stopProcessGroup = stopProcessGroup
        self.loadPlaceFiles = loadPlaceFiles
        self.queuePlacesRoot = queuePlacesRoot
        self.runTimes = runTimes
        self.openFileIDs = openFileIDs
        self.localConnections = localConnections
        self.runHands = runHands
        self.clock = clock
        self.timeZone = timeZone
        self.builtAt = builtAt
        self.monotonicClock = monotonicClock
        self.preferredLanguages = preferredLanguages
        self.adbActions = adbActions
        self.adbLauncher = adbLauncher
        self.virtualDevices = virtualDevices
        self.iosActions = iosActions
        self.coreDevice = coreDevice
        self.deviceShutter = deviceShutter ?? .live(coreDevice)
        self.samplingSleep = samplingSleep
        self.retentionSleep = retentionSleep
        self.releases = releases
        self.slowCycleThreshold = slowCycleThreshold
        self.helperStallThreshold = helperStallThreshold
        self.reviewCommands = reviewCommands
        self.limitsProbe = limitsProbe
        self.resumeServers = resumeServers
        self.claudeLimitNotes = claudeLimitNotes
        self.windowStartsRuns = windowStartsRuns
        self.ownerChoosesCaptures = ownerChoosesCaptures
    }

    static func defaultSleep(_ seconds: TimeInterval) async throws {
        try await Task.sleep(for: .seconds(seconds))
    }
}

/// What the first runtime stage produces. These five used to be five optional
/// fields set in one method and cleared in one method: either all of them exist or
/// none do, and nothing in the type system said so, so seventeen call sites checked
/// the invariant by hand. One optional says it once.
struct RuntimeFoundation {
    let paths: ApplicationPaths
    let logger: DiagnosticsLogger
    /// The settings a session or the owner's editor changes (task 558).
    let settings: SettingsDesk
    let hookManager: StableHookManager
    let exporter: DiagnosticExporter
}

/// What the persistence stage produces. The store and the coordinator that writes
/// through it are opened together and torn down together.
struct RuntimeStore {
    let persistence: PersistenceMode
    let incidents: IncidentCoordinator
}

/// What the IPC stage produces: the router the socket serves, the socket itself,
/// and the calls to the window that travel over it.
struct RuntimeSocket {
    let router: RequestRouter
    let server: any LiveIPCServing
    let appCalls: AppCallBroker
}

/// The composition root of the helper process and the owner of everything that has
/// to outlive a single request.
///
/// It is one actor on purpose. The sampler, the drain workers and the request
/// handler share the pending buffers and one settings snapshot; separating them into
/// their own actors would buy a boundary and pay for it with two hops on every
/// sampling tick, and would still leave the question of who owns the buffers. What
/// was actually wrong was that twenty areas were written out in one file, so a
/// change to any of them meant reading all of it, and that eighteen optional fields
/// encoded one invariant — "the stage this needs has come up" — which seventeen call
/// sites then checked by hand.
///
/// So: the state a stage produces is one value per stage, `requireX()` states the
/// invariant once, and the areas live in their own files — `+Sampling`, `+Telegram`,
/// `+Requests` — as extensions on this same actor. This file keeps the type, its
/// state, and the stage lifecycle those files are hung from.
public actor LiveHelperDaemon: HelperRequestHandling {
    let baseDirectory: URL
    /// Where the socket, the journal and the notices go
    /// (`HelperPlaces`): under [baseDirectory] unless the caller says.
    let places: HelperPlaces
    let bundle: Bundle
    let termination: RuntimeTerminationSignal
    let shared = LiveHelperSharedState()
    /// Concrete rather than `any TelegramCredentialStore`: the daemon needs the one
    /// method the protocol has no business carrying — the single keychain read that
    /// seeds what the panel sees.
    let credentials: ObservedTelegramCredentialStore
    let binding: TelegramBindingCoordinator
    let telegramCallbacks = TelegramCallbackRegistry()
    let dependencies: LiveHelperDaemonDependencies
    let processProvider: any ProcessProviding
    /// The process table read now for a request, shared by the requests that
    /// came together (`FreshScans`).
    let processScans: FreshScans<[ProcessSnapshot]>
    let sessionRegistry = LiveStopSessionRegistry()
    /// What sessions said about their own work, kept beside the settings.
    /// See `LiveHelperDaemon+Summary.swift`.
    nonisolated let sessionSummaries: SessionSummaryBook
    /// Since when the rows call or hold a job, and what of it the owner has
    /// seen, for the helper after this one (task 550).
    nonisolated let keptEpisodes: KeptEpisodeBook
    /// The folders of settings of their own the owner's sessions run with
    /// (task 590).
    nonisolated let agentFolders: AgentFolderBook
    /// Each session's own conversation, kept on disk beside the summaries.
    /// See `LiveHelperDaemon+Summary.swift`.
    nonisolated let sessionConversations: SessionConversationBook
    /// The pickers of Claude Code sessions the picker guard holds for the
    /// owner's answer from the window. See `LiveHelperDaemon+Picker.swift`.
    nonisolated let pickerDesk = PickerDesk()
    /// The questions of permission of Claude Code sessions the permission
    /// guard holds for the owner's answer from the window. See
    /// `LiveHelperDaemon+Permission.swift`.
    nonisolated let permissionDesk = PermissionDesk()
    /// The pickers that stand in their consoles with no guard holding them.
    /// See `LiveHelperDaemon+Picker.swift`.
    var consoleQuestionWatch = ConsoleQuestionWatch()
    /// The sessions whose turn the bridge's end may have cut, until their
    /// next word says. See `LiveHelperDaemon+Permission.swift`.
    nonisolated let turnsLikelyCut = CutTurnGuesses()
    /// The sessions whose turn the owner cut from the window, until Claude
    /// Code says so itself. See `LiveHelperDaemon+Permission.swift`.
    nonisolated let ownersCuts = OwnersCuts()
    let supervisor: RuntimeSupervisor
    let databaseRecovery: DatabaseRecovery

    var foundation: RuntimeFoundation?
    var store: RuntimeStore?
    var sleepController: (any SleepControlling)?

    /// The previous cycle, kept so this one can tell what happened in between.
    ///
    /// The wall clock runs through a system sleep and `systemUptime` does not, so
    /// the two deltas differ by exactly the sleep. Whether the hold was standing
    /// has to come from here too: waking is what puts the hold back, so asking
    /// after the fact always answers yes and always answers uselessly.
    var lastCycle: (wall: Date, monotonic: TimeInterval, holdStanding: Bool)?

    /// The stretch of not staying awake the machine is in, if it is in one.
    var sleepEpisode = SleepEpisode()

    /// When the sampling loop last turned, on the clock that stops while the
    /// machine sleeps, and what came of the turn this one follows: how long the
    /// helper stood still, if long enough to tell. See `noteLoopTurn()`.
    var lastLoopTurn: TimeInterval?
    var pendingHelperStall: HelperStallRuleInput?

    /// Whether the effect of the hold last disagreed with the intent, so the
    /// journal gets one line when it starts and one when it stops rather than one
    /// every five seconds for as long as it lasts.
    var holdEffectDisagreed = false
    /// The last intent, kept only so the decision can be asymmetric about its
    /// thresholds. See `SleepDecision.decide`.
    var lastSleepIntent = SleepIntent.none
    /// The last answer of each session's turn, when it came, and
    /// whether the guard sent that turn back (`TurnAnswer`).
    var turnAnswers: [String: TurnAnswer] = [:]
    /// The heat and the battery the last sleep decision read: the gate of
    /// runs for while the owner is away decides on the same (task 152).
    var lastSleepThermal: ThermalLevel = .nominal
    var lastSleepBattery: BatteryReading?
    /// Whether the owner is away, as last read; nil with no task waiting
    /// for that.
    var lastPresence: PresenceReading?
    var lastAwayGate: AwayGateReading?
    /// A run for while the owner is away goes or waits, and power and heat
    /// allow it: the next sleep decision keeps the Mac from idle sleep.
    var lastAwayRunWants = false
    /// A review's program went at the last look (task 390): the Mac stays
    /// awake for it as for a run while the owner is away.
    var lastReviewGoing = false
    /// Whether a process scan of this run has counted the agents. Until one
    /// has, the zero the helper decides by is nobody's count, and a release it
    /// asks for would let go of a hold the previous run left standing.
    var hasCountedAgents = false

    /// When the current closed-lid stretch began. `nil` is an open lid.
    ///
    /// The stretch rather than the hold, because the hold also stands with the
    /// lid up while agents work and there is nothing to limit there. A lid the
    /// kernel would not answer for counts as shut: a guard against a reading
    /// that lied must not be switched off by a reading that lied.
    var lidClosedSince: Date?

    /// What the power source said the last time it was read, so the next read
    /// can tell that the charger has just gone in. `nil` before the first
    /// reading, and on a cycle that could not read it — neither is a change.
    var lastWallPower: Bool?

    /// Whether the charger has gone in since the rules last looked.
    ///
    /// A latch rather than a comparison made on the spot, because `applySleep`
    /// runs **twice** per cycle: once at the top of the sampling loop, and again
    /// inside the pass. A plain comparison against the previous reading is true
    /// on the first of those and false on the second, and the second is the one
    /// the rules read — so the attach was computed correctly and then thrown
    /// away, every time, for as long as this shipped that way. Cleared where the
    /// rule input is handed over, which is the only place that counts as looked.
    var wallPowerAttachPending = false

    /// What the last sleep decision was made from, kept for the rule that judges
    /// it.
    ///
    /// Kept rather than read again: the charge and the lid would answer a second
    /// time with different numbers, and a rule judging one reading while the
    /// controller acted on another is the quiet kind of disagreement this project
    /// has already paid for. `nil` until the first decision of the run.
    var lastLidHold: LidHoldRuleInput?
    var sessions: SessionTracker?
    var socket: RuntimeSocket?
    var stopCoordinator: StopCoordinator?
    /// Where phone leases are decided, and what the hook bridge's guard reads
    /// without entering this actor: the desk, the phones last listed and the
    /// CoreDevice identifiers. A lock of its own, because a sampling cycle
    /// holds this actor for seconds and the bridge waits one. See
    /// `LiveHelperDaemon+DeviceLease.swift`.
    nonisolated let deviceLeaseState = DeviceLeaseState()
    /// The desk, made with persistence, which keeps its leases.
    nonisolated var deviceLeaseDesk: DeviceLeaseDesk? { deviceLeaseState.desk }
    /// The journal of installs the guard let through without a lease, made
    /// with persistence beside the desk.
    nonisolated var deviceLeaseJournal: DeviceLeaseJournal? { deviceLeaseState.journal }
    /// Where heavy runs are given places, and what its routes read without
    /// entering this actor: the desk and the connections that asked it. See
    /// `LiveHelperDaemon+LoadDesk.swift`.
    nonisolated let loadDeskWiring = LoadDeskWiring()
    /// The desk as it last changed, shown by every snapshot published.
    var loadDeskShown: LoadDeskState?
    /// The projects' queues as they last changed (task 544), and what sessions
    /// ask of the owner about them.
    var queuesShown: [ProjectQueueState]?
    var queueAsks = QueueAsks() {
        didSet { if queueAsks.kept != oldValue.kept { saveQueueAsks() } }
    }
    /// What the projects' own files ask of the owner (task 616), the projects
    /// they are of besides those of the trackers, and the look that goes.
    var queueFileAsks = QueueFileAsks()
    var queueFileProjects: Set<String> = []
    var queueFileLook: Task<Void, Never>?
    /// Nil till it was read: what is written before would be lost.
    var queueAsksFile: QueueAsksFile?
    /// The queues shown and not kept (task 604), as the owner allowed them.
    var outsideQueues: [OutsideQueue] = []
    var outsideQueuesFile: OutsideQueuesFile?
    /// What the last cycle measured of heavy runs, laid over the desk by
    /// every snapshot published (task 150): its own field, as every grant
    /// replaces `loadDeskShown` with the desk's bare state.
    var loadRunsShown: LoadRunsShown?
    /// The load block's counting, and what its last cycle found (task 606).
    var machineLoad = MachineLoadState()
    var machineLoadShown: MachineLoad?
    /// The virtual devices the owner turned off (task 606).
    var deviceShutdowns = DeviceShutdowns()
    /// The watch of heavy runs past the queue between cycles.
    var loadRunWatch = LoadRunWatchState()
    /// The watch of places held for nothing between cycles (task 552).
    var placeWatch = PlaceWatchState()
    /// The sessions that go on by themselves after an error (task 642).
    var resumeState = ResumeState()

    /// Which processes are build daemons, for the watch of heavy runs and for
    /// the list of processes, read once a cycle.
    var buildDaemonReadings = BuildDaemonReadings()
    /// The sessions' last Bash calls, for a run noticed heavy to be found
    /// among them (task 463).
    var heavyRunCalls = HeavyRunCalls()
    /// Signals the runs of the idle class the load desk tells to give their
    /// places up (task 152).
    var loadYieldWatch: Task<Void, Never>?
    /// Stops and wakes the trees of paused runs whenever the desk's word of
    /// them changes (task 152).
    var loadFreezeWatch: Task<Void, Never>?
    /// Publishes the snapshot again whenever the desk changes a lease, the
    /// timer's hand-overs included, which no route is there to answer.
    var deviceLeaseWatch: Task<Void, Never>?
    /// Publishes the snapshot again whenever the journal gains a record.
    var deviceLeaseJournalWatch: Task<Void, Never>?
    /// Whether a snapshot holds the turn to read the desk and the journal,
    /// and who waits for it next. See `takeLeaseTurn()`.
    var leaseTurnTaken = false
    var leaseTurnWaiters: [CheckedContinuation<Void, Never>] = []
    /// Whether the last cycle's `tick()` at the desk failed to write, so a
    /// store that keeps failing is logged once, not every cycle.
    var deviceLeaseTickFailing = false
    /// The project trackers the window has asked about: a desk, a watch and
    /// a feed each, kept until the helper stops. See
    /// `LiveHelperDaemon+Tracker.swift`.
    var trackerState = TrackerState()
    /// What the helper keeps of the changes of sessions (task 453).
    var sessionChanges = SessionChangesState()
    /// The watch over the prompts macOS shows in the app's name, from the
    /// socket's start to its stop: see `LiveHelperDaemon+PrivacyPrompts.swift`.
    var privacyPromptTask: Task<Void, Never>?
    /// The requests of the prompts the window was told of and whose answer
    /// has not come, oldest first.
    var privacyPromptsTold: [String] = []
    var samplingTask: Task<Void, Never>?
    /// Silenced sessions that were nowhere in the list, and for how many cycles.
    /// A silence is not released after the first such cycle
    /// (`WatchPace.looksToBeGone`) — see
    /// `watchAgainWhatIsWorkingAgain`.
    var absentSilences: [String: Int] = [:]
    /// Sessions placed in a section of the owner's that were nowhere in the
    /// list, and for how many cycles, forgotten when a silence is — see `forgetTheSectionsOfWhatIsGone`.
    var absentPlacements: [String: Int] = [:]
    /// The agent session each placed row was last seen carrying, kept past
    /// the row: a row that is gone no longer says it, and the conversation it
    /// carried is how its place finds the process that resumed it. See
    /// `forgetTheSectionsOfWhatIsGone`.
    var placedConversations: [String: String] = [:]
    /// The agent session each silenced row was last seen carrying, kept past
    /// the row for the reason a place's is: it is how the silence finds the
    /// row that carries the conversation on. See
    /// `handTheSilencesToTheirConversations`.
    var silencedConversations: [String: String] = [:]
    /// The rows given the silence of a row standing beside them with the
    /// same conversation, each once: one the owner unsilences stays heard.
    /// See `handTheSilencesToTheirConversations`.
    var silencesLent: Set<String> = []
    /// The agent session each row of the last cycle carried, for a silence or
    /// a place the owner gives before the next one. See
    /// `rememberTheConversationsOfTheRows`.
    var rowConversations: [String: String] = [:]
    /// Whether a cycle has told `rowConversations` yet. Before it, every row
    /// is new to its conversation, the ones the owner left heard included.
    var rowConversationsKnown = false
    /// The last conversation each Claude Code row named, for a phone's lease
    /// to follow its process to a new session. See
    /// `handTheLeasesToTheirNewSessions`.
    var claudeRowConversations = ClaudeRowConversations()
    /// The thread each Codex window last showed alone, for a phone's lease
    /// to follow the window to its next thread. See
    /// `handTheLeasesToTheirNewSessions`.
    var codexWindowThreads = CodexWindowThreads()
    /// On Linux, the threads of codex conversations the window started, kept
    /// past their processes (`OwnSessionOrigin`); nil until read from their
    /// file. Always empty on macOS.
    var ownByOrigin: [OwnSessionEntry]?
    /// On Linux, the rows the last cycle found the window's process above
    /// (`OwnSessionOrigin.fromWindow`), for the owner's press to keep them his
    /// before the next cycle finds them again.
    var ownFromWindow: Set<String> = []
    /// The last limits of a Claude subscription each login's status line
    /// said, read back from the database at the start and written there on
    /// each change. See `takeRateLimits(_:)`.
    var rateLimitBook = RateLimitBook()
    /// How full each conversation's context is, as its status line last
    /// said. Read from its file when the paths are known and written back
    /// by the cycle after a change. See `takeRateLimits(_:)`.
    var sessionContextBook = SessionContextBook()
    /// What each session's status line last said of its login's limits, to
    /// tell a new answer from an idle repeat. Read from its file when the
    /// paths are known and written back by the cycle after a change. See
    /// `takeRateLimits(_:)`.
    var sessionLimitsBook = SessionLimitsBook()
    /// The last limits of the codex subscription its threads' files said.
    /// Read from its file when the paths are known and written back by the
    /// cycle after a change. See `takeCodexTokenCounts(of:)`.
    var codexRateLimitBook = CodexRateLimitBook()
    /// What the owner was told about those limits. Read from its file when
    /// the paths are known and written back as it changes. See
    /// `stepLimitCalls(at:)`.
    var limitCallBook = LimitCallBook()
    /// What is wrong in the settings file, as the last look at it said.
    var settingsProblemsShown: SettingsProblems?
    /// What is remembered of updates, read from its file when the paths are
    /// known (`UpdateMemory`), and whether its last writing failed.
    var updateMemory = UpdateMemory()
    var updateMemoryUnsaved = false
    var updateCheck: RunningUpdateCheck?
    /// The settings the window lives by, as they are in force (task 561).
    var windowSettingsShown: [String: JSONValue]?
    /// The numbers of the helper's the window says in its words.
    var helperValuesShown: [String: Int]?
    /// The window's numbers and shortcuts that are not at their default (task
    /// 564).
    var windowValuesShown: [String: JSONValue]?
    /// `settings.json` still holds the settings and the state: they could not
    /// be moved yet (`moveSettings`).
    var settingsStayBehind = false
    /// Why they could not, once told to the journal.
    var settingsMoveTrouble: String?
    /// The colours of the sections still lie with the state
    /// (`moveSectionColours`).
    var sectionColoursStayBehind = false
    /// The folders last looked through for those of which only the hash is
    /// known (`nameSectionColours`).
    var foldersNamed: Set<String> = []
    /// What is kept beside the settings under the owner's lock (task 560).
    var settingLocks = SettingLocks()
    /// The last writing of them failed: what they hold is not on disk.
    var settingLocksUnkept = false
    /// Why the line of one of them could not be written, once told.
    var settingLinesTrouble: String?
    /// The changes of them that wait for the owner's press.
    var settingAsks = SettingAsks(mark: String(UUID().uuidString.prefix(8)).lowercased())
    /// Till when an ask kept over a restart waits for its session to be seen
    /// again (`settleSettingSessions`).
    var settingAsksRecalledUntil: Date?
    /// The owner's answers on their way to the sessions: about settings and
    /// about queues (task 544).
    var ownerAnswers: [OwnerAnswer] = []
    /// What the window is asked to type of them now.
    var answerSaying: [UUID: Task<Void, Never>] = [:]
    /// What follows a change of the settings, one after another
    /// (`followUp`), and the keys that wait for it.
    var followingUp: Task<Void, Never>?
    var settingsToFollow: Set<String> = []
    /// Telegram on its way to what `telegram.on` says (`settleTelegram`).
    var telegramSettling: Task<Void, any Error>?

    /// Made on first use by `limitsProbe()`.
    var madeLimitsProbe: (any LimitsAsking)?
    /// How full each codex thread's context is, as its file last said, by
    /// the thread's id in lower case: the threads of the last cycle's codex
    /// rows. Not kept on disk: the file says it again at the first cycle
    /// after a restart. See `takeCodexTokenCounts(of:)`.
    var codexContexts: [String: ContextWindow] = [:]
    /// The codex rows of the last cycle whose window shows a thread nothing
    /// names yet (`SessionDelta.rowsOnUnknownThreads`): their conversation
    /// may still be the thread before `/new`, whose context they get none of.
    var codexRowsOnUnknownThreads: Set<String> = []
    /// The last model each conversation's hooks named (task 329).
    var sessionModelBook = SessionModelBook()
    /// When each row's process took its conversation, by row id, where long
    /// after it began (`SessionDelta.conversationsTakenAt`), as of the last
    /// cycle.
    var conversationsTakenAt: [String: Date] = [:]
    /// The hook configurations' stamp Codex's server state was last read
    /// at, and whether it gave Codex's sessions the lease tools. See
    /// `readCodexLeaseTools()`.
    var codexLeaseToolsReading: String?
    /// The checkout each folder a row works in belongs to, read once a folder.
    /// See `GitProject`.
    var gitProjects = GitProjects()
    /// What each session's root process runs. See `CLIVersions`.
    var cliVersions = CLIVersions()
    /// When each session's conversation began. See `ConversationStarts`.
    var conversationStarts = ConversationStarts()
    /// Which of Claude Code's jobs were without a process last cycle. See
    /// `UnloadedJobWatch`.
    var unloadedJobWatch = UnloadedJobWatch()
    /// Of whom of Saqlume's sessions it is not known yet whether they sleep.
    /// See `LeaseSleeperWatch`.
    var leaseSleeperWatch = LeaseSleeperWatch()
    var lidReleaseGrace: LidReleaseGrace?
    var watchPace = WatchPace()
    /// The codex threads the panel showed as rows, for their grey rows: see
    /// `CodexThreadMemory`. Read from its file when the paths are known.
    var codexThreadMemory = CodexThreadMemory()
    /// Silenced sessions that were working when the owner silenced them and have
    /// not been seen stopped since. Their work does not release the silence —
    /// see `watchAgainWhatIsWorkingAgain`. Kept in memory only: a helper that
    /// restarts forgets it, and releases such a session on its first cycle, the
    /// way it did before this was kept at all.
    var silencedAtWork: Set<String> = []

    var persistenceDrainTask: Task<Void, Never>?
    var ruleDrainTask: Task<Void, Never>?
    /// Set by the route that empties the installation, not by the one that stops
    /// the helper. The data folder is on its way to the Trash, and the journal's
    /// last line would land after it went — the logger recreates a logs directory
    /// that has gone, deliberately, so that one disappearance does not silence
    /// diagnostics for good. A helper told why it is stopping can hold its tongue
    /// instead.
    ///
    /// It hung on the stop once, and then every stop asked for over IPC was
    /// silent — including the one the registration cycle makes before it puts a
    /// new helper in place, which is not a removal at all. A helper that went
    /// down deliberately looked exactly like one that had disappeared.
    var isStoppingForUninstall = false
    /// The desk whose commands go out with saqlume (task 357), kept past
    /// `stopTrackers` for that.
    var removedDesk: RoutineDesk?
    var initialHookSetup: Task<Void, Never>?
    /// The bridge inside the bundle as the helper last saw it, so that a
    /// bundle rebuilt under a running helper is noticed for the price of one
    /// `stat` a cycle.
    var bridgeSource: (url: URL, stamp: BridgeSourceStamp?)?
    var ruleDrainRequested = false
    var recoveryTask: Task<Void, Never>?
    var updateTask: Task<Void, Never>?
    var retentionTask: Task<Void, Never>?
    var incidentState = LiveIncidentState()
    var ruleWindows = RuleWindowTracker()
    var reportedDropCount = 0
    /// The `cmux events` orphans of dead windows signalled so far, kept across
    /// cycles so that the one that ignores `SIGTERM` is killed 30 s later.
    /// Built at the first cycle from the dependencies; see `reapOrphans`.
    var orphanReaper: OrphanReaper?
    /// Who held the pseudo-terminals at the last walk, kept so that a walk
    /// happens at most once a minute. Built at the first cycle that needs it;
    /// see `ptyPoolInput`.
    var ptyHolderCensus: PtyHolderCensus?
    var pendingAgentSamples: [AgentSample] = []
    /// Which tree each process came from, kept across cycles because a process is
    /// worth reporting exactly when the tree that would have answered is gone.
    var descendantMembership = DescendantMembership()
    /// The owner's sessions a rule may still name on Linux: each kept while a
    /// rule's input points at it, past the end of the session as the claims
    /// above are (task 109). Empty on macOS, where every session is named.
    var rulesNamedSessions: Set<String> = []
    /// What the database holds of `descendantMembership`, as of the last write
    /// that went through. `nil` until the claims on file have been read: a write
    /// before that would take every claim it has not heard of for one to delete.
    var membershipOnDisk: DescendantMembership?
    /// What the database holds of `claudeRowConversations`, as of the last
    /// write that went through; `nil` until it has been read, as with
    /// `membershipOnDisk`.
    var claudeRowConversationsOnDisk: [String: String]?
    /// What the database holds of `codexWindowThreads`, as of the last write
    /// that went through; `nil` until it has been read, as with
    /// `membershipOnDisk`.
    var codexWindowThreadsOnDisk: [ProcessIdentity: String]?
    /// What the database holds of `trackerState.projects`, as of the last
    /// write that went through; `nil` until it has been read, as with
    /// `membershipOnDisk`.
    var trackerProjectsOnDisk: Set<String>?
    /// Totals from the last `ps`, because a share is the difference between two of
    /// them and there is nowhere else to keep the first one.
    var systemProcessCPU = SystemProcessCPUMeter()
    /// The process rows the last cycle composed, including the ones it did not
    /// publish. Kept so that the length control in the panel is answered by a cut
    /// of a measurement already made — see `republishConsumerRows()`.
    var lastConsumerComposition: ConsumerComposition?
    /// The last cycle's measurement of the processes, ready to be composed again
    /// with other settings. Kept so that a pin is answered with the list it asks
    /// for rather than with the next cycle — see `republishPins()`.
    var consumerComposer: ((Settings) -> ConsumerComposition)?
    /// What each address on the network answered when asked for the serial
    /// printed on the phone — and a key with no serial for a phone that was
    /// asked and said nothing.
    ///
    /// Kept because the panel asks for these facts every three seconds while it
    /// is open, and a round trip to the phone has no business happening on every
    /// one of them. The silent ones are kept for the same reason: a phone asked
    /// once and asked for ever are different costs.
    ///
    /// Written with `updateValue(_:forKey:)` rather than through the subscript:
    /// assigning `nil` to a dictionary of optionals removes the key, and «asked,
    /// said nothing» is exactly what has to stay. See `adbFacts()`.
    var phoneSerials: [String: String?] = [:]
    /// When the serial ask of each address last failed — the phone dropped
    /// off mid-question, or the deadline passed — for an address that has no
    /// answer in `phoneSerials` yet. A failure is not «said nothing»: the
    /// address is asked again once `serialRetry` has passed.
    var phoneSerialFailures: [String: Date] = [:]

    /// When the ask of what a phone says about itself last failed, by
    /// connection: no answer, so `phoneSays` keeps none, and the phone is
    /// asked again once `serialRetry` has passed.
    var phoneSaysFailures: [String: Date] = [:]
    /// What each phone said about itself — who made it, its name, its Android —
    /// by the server's name for it, and `AdbPhoneSays.nothing` for a phone that
    /// was asked and said nothing. Kept for the same reasons as the serials
    /// above, but asked of a phone on the cable as well: the server's list has
    /// no word for any of it anywhere.
    var phoneSays: [String: AdbPhoneSays] = [:]
    /// What each iOS device said about itself, by the UDID it is known by, with
    /// the times that govern when it is asked again.
    ///
    /// Kept for the same reason the serials above are, and — unlike them —
    /// deliberately not dropped when the device leaves the list: over Wi-Fi the
    /// leaving is often the Mac's own doing, and a memory cleared by absence
    /// asked again on every return. See `details(of:)`.
    ///
    /// Seeded from the database on first use, and written back to it on every
    /// answer, so that a phone that lives on Wi-Fi keeps its name across a
    /// restart of this helper without ever being spoken to over the network.
    var iosDetails: [String: IosDeviceMemory] = [:]
    /// Whether the seeding above has happened. It is done once because this
    /// helper is the only writer of that table.
    var hasLoadedIosNames = false
    /// What Xcode last said of each phone the block shows, so that a change is
    /// written to the log once rather than on every three-second question.
    var xcodeSaid: [String: XcodeDeviceFacts] = [:]
    /// Whether the last question to CoreDevice failed, so that a failure that
    /// lasts is written down once and not every three seconds.
    var xcodeUnreadable = false
    /// The same for `simctl`, which is asked beside it.
    var simulatorsUnreadable = false
    /// What `simctl` listed last, given again while it fails: see
    /// `simulators()`.
    var simulatorsListed: [IosSimulatorFact] = []
    /// What `xcdevice list` said last, by UDID, and nothing when it failed.
    /// Kept because the tool takes seconds where the block asks every three:
    /// see `listing(wanted:)`.
    var xcdeviceSaid: [String: Bool]?
    /// When that was heard, in monotonic seconds; nothing before the first
    /// answer.
    var xcdeviceAskedAt: TimeInterval?
    /// The question to `xcdevice` still out, so that there is never a second.
    var xcdeviceQuestion: Task<Void, Never>?
    var pendingSessionRecords: [String: SessionPersistenceRecord] = [:]
    var pendingSessionOrder: [String] = []
    var telegramSession: (any LiveTelegramRuntimeSession)?
    /// Moves on each session `startTelegramSession` puts in place: a start that
    /// failed clears the field only while it still holds that session.
    var telegramSessionStamp: UInt64 = 0
    var isStartingTelegram = false

    public init(
        baseDirectory: URL,
        places: HelperPlaces? = nil,
        bundle: Bundle = .main,
        termination: RuntimeTerminationSignal
    ) {
        let places = places ?? HelperPlaces(base: baseDirectory)
        let dependencies = LiveHelperDaemonDependencies(
            makeSleepController: {
                SystemServices.sleepController(
                    holdsLid: HelperInstallation.isTheAccountsOwn(
                        baseDirectory: baseDirectory),
                    markerDirectory: baseDirectory
                        .appendingPathComponent("run", isDirectory: true)
                )
            },
            presenceFacts: SystemServices.presenceFacts(clamshell: SystemServices.clamshellState()),
            codexTurns: CodexTurnStopper(),
            installsHooksOnFirstLaunch: Self.installsHooks(baseDirectory: baseDirectory, places: places),
            credentialStore: Self.installedCredentialStore(baseDirectory: baseDirectory)
        )
        self.baseDirectory = baseDirectory
        self.places = places
        sessionSummaries = SessionSummaryBook(url: Self.summariesURL(in: baseDirectory), keptFor: nil)
        keptEpisodes = KeptEpisodeBook(url: Self.episodesURL(in: baseDirectory))
        agentFolders = AgentFolderBook(
            url: Self.agentFoldersURL(in: baseDirectory), rules: dependencies.agentFolderRules(baseDirectory))
        sessionConversations = Self.conversationBook(in: baseDirectory)
        self.bundle = bundle
        self.termination = termination
        self.dependencies = dependencies
        credentials = ObservedTelegramCredentialStore(
            wrapping: dependencies.credentialStore,
            shared: shared
        )
        databaseRecovery = dependencies.databaseRecovery
        processProvider = dependencies.processProvider
        processScans = FreshScans { [provider = dependencies.processProvider] in
            try provider.snapshot()
        }
        binding = TelegramBindingCoordinator(
            store: credentials,
            onPendingChanged: { [shared] pending in
                shared.mutateTelegramChannel { $0.bindPending = pending }
            }
        )
        supervisor = RuntimeSupervisor()
    }

    init(
        baseDirectory: URL,
        places: HelperPlaces? = nil,
        bundle: Bundle = .main,
        termination: RuntimeTerminationSignal,
        dependencies: LiveHelperDaemonDependencies
    ) {
        self.baseDirectory = baseDirectory
        self.places = places ?? HelperPlaces(base: baseDirectory)
        sessionSummaries = SessionSummaryBook(url: Self.summariesURL(in: baseDirectory), keptFor: nil)
        keptEpisodes = KeptEpisodeBook(url: Self.episodesURL(in: baseDirectory))
        agentFolders = AgentFolderBook(
            url: Self.agentFoldersURL(in: baseDirectory), rules: dependencies.agentFolderRules(baseDirectory))
        sessionConversations = Self.conversationBook(in: baseDirectory)
        self.bundle = bundle
        self.termination = termination
        self.dependencies = dependencies
        credentials = ObservedTelegramCredentialStore(
            wrapping: dependencies.credentialStore,
            shared: shared
        )
        databaseRecovery = dependencies.databaseRecovery
        processProvider = dependencies.processProvider
        processScans = FreshScans { [provider = dependencies.processProvider] in
            try provider.snapshot()
        }
        binding = TelegramBindingCoordinator(
            store: credentials,
            onPendingChanged: { [shared] pending in
                shared.mutateTelegramChannel { $0.bindPending = pending }
            }
        )
        supervisor = RuntimeSupervisor()
    }

    /// Where this installation's Telegram secrets live.
    ///
    /// Named from the directory the installation actually occupies, so a helper
    /// started on a temporary home — which is how both suites start it — cannot
    /// reach the owner's token. See `TelegramKeychainService` for what that fixed.
    /// Whether this helper puts the hooks in at its first start: the
    /// account's own on macOS; on Linux only an installed copy (task 110), as
    /// a helper started out of a build folder has no bridge published to
    /// point them at, and its mark of the first start would keep the real
    /// installation from ever doing it.
    static func installsHooks(baseDirectory: URL, places: HelperPlaces) -> Bool {
        #if os(Linux)
        places.isInstalled
        #else
        HelperInstallation.isTheAccountsOwn(baseDirectory: baseDirectory)
        #endif
    }

    static func installedCredentialStore(
        baseDirectory: URL,
        installed: HelperPlaces? = HelperInstallation.installedPlaces()
    ) -> KeychainStore {
        KeychainStore(
            service: TelegramKeychainService.name(
                baseDirectory: baseDirectory,
                realHomeDirectory: TelegramKeychainService.realHomeDirectory(),
                installed: installed
            )
        )
    }

    /// Nothing but a turn on this actor: `HelperStallWatch` knocks with it,
    /// and a knock that does not come back is the actor held, or the pool
    /// with no thread left to run it on.
    public func heartbeat() {}

    public func components() -> HelperRuntimeComponents {
        HelperRuntimeComponents([
            .paths: HelperRuntimeComponent(
                start: { [weak self] in try await self?.startPaths() },
                shutdown: { [weak self] in await self?.shutdownPaths() }
            ),
            .persistence: HelperRuntimeComponent(
                start: { [weak self] in try await self?.startPersistence() },
                shutdown: { [weak self] in await self?.shutdownPersistence() }
            ),
            .sessions: HelperRuntimeComponent(
                start: { [weak self] in try await self?.startSessions() }
            ),
            .sleep: HelperRuntimeComponent(
                start: { [weak self] in try await self?.startSleep() },
                shutdown: { [weak self] in await self?.shutdownSleep() }
            ),
            .ipc: HelperRuntimeComponent(
                start: { [weak self] in try await self?.startIPC() },
                stopAccepting: { [weak self] in try await self?.stopIPC() },
                shutdown: { [weak self] in try await self?.stopIPC() }
            ),
            // The sampling flush is the whole final pass: one more sample, then the
            // workers that drain rules, deliver and persist. Persistence registered
            // the same work again, which ran it a second time after Telegram had
            // already stopped delivering.
            .sampling: HelperRuntimeComponent(
                start: { [weak self] in try await self?.startSampling() },
                stopAccepting: { [weak self] in await self?.stopSampling() },
                flush: { [weak self] in await self?.flushSampling() },
                shutdown: { [weak self] in await self?.stopSampling() }
            ),
            .telegram: HelperRuntimeComponent(
                start: { [weak self] in try await self?.startTelegram() },
                stopAccepting: { [weak self] in await self?.stopTelegramInput() },
                flush: { [weak self] in try await self?.flushTelegramAccepted() },
                shutdown: { [weak self] in await self?.shutdownTelegramOwnership() }
            ),
        ])
    }

    /// The stage products a caller needs, or the one error that says a stage has not
    /// come up. These used to be written out at every call site, once per optional
    /// field, which is how a single invariant turned into seventeen hand checks.
    func requireFoundation() throws -> RuntimeFoundation {
        guard let foundation else { throw LiveHelperDaemonError.stageUnavailable }
        return foundation
    }

    func requireStore() throws -> RuntimeStore {
        guard let store else { throw LiveHelperDaemonError.stageUnavailable }
        return store
    }

    /// Where the signature cache keeps its verdicts, beside the settings.
    static func signaturesURL(in baseDirectory: URL) -> URL {
        baseDirectory.appendingPathComponent("signatures.json")
    }

    /// Where `CodexThreadMemory` keeps its list, beside the settings.
    static func codexThreadsURL(in baseDirectory: URL) -> URL {
        baseDirectory.appendingPathComponent("codex-threads.json")
    }

    /// Where `SessionContextBook` keeps the contexts, beside the settings.
    static func sessionContextURL(in baseDirectory: URL) -> URL {
        baseDirectory.appendingPathComponent("session-context.json")
    }

    /// Where `SessionLimitsBook` keeps the sessions' last limits, beside the
    /// settings.
    static func sessionLimitsURL(in baseDirectory: URL) -> URL {
        baseDirectory.appendingPathComponent("session-limits.json")
    }

    static func codexLimitsURL(in baseDirectory: URL) -> URL {
        baseDirectory.appendingPathComponent("codex-limits.json")
    }

    static func agentFoldersURL(in baseDirectory: URL) -> URL {
        baseDirectory.appendingPathComponent("agent-folders.json")
    }

    static func limitCallsURL(in baseDirectory: URL) -> URL {
        baseDirectory.appendingPathComponent("limit-calls.json")
    }

    func requireStopCoordinator() throws -> StopCoordinator {
        guard let stopCoordinator else { throw LiveHelperDaemonError.stageUnavailable }
        return stopCoordinator
    }

    func startPaths() async throws {
        pickerDesk.onChange { [weak self] key in
            Task { await self?.showPicker(key) }
        }
        permissionDesk.onChange { [weak self] key in
            Task { await self?.showPermission(key) }
        }
        permissionDesk.onBridgeGone { [weak self] key, question in
            self?.bridgeGone(key, question)
        }
        let isNewInstallation = InitialHookSetup.isNewInstallation(at: baseDirectory)
        let initializeHooks = dependencies.installsHooksOnFirstLaunch && isNewInstallation
        let paths = try ApplicationPaths(places: places)
        let logger = try DiagnosticsLogger(logsDirectory: paths.logsURL)
        let settings = SettingsDesk(
            data: paths.baseDirectory, catalog: SettingCatalog(host: dependencies.settingHost), clock: dependencies.clock,
            trouble: { [weak self] error in
                Task { await self?.logFailure(component: "settings", operation: "journal", error: error) }
            })
        do {
            windowSettingsShown = Self.windowSettings(await settings.values)
            helperValuesShown = Self.helperValues(await settings.values)
            windowValuesShown = await settings.values.windowValues
            shared.set(tuned: await settings.values)
            try await loadSettings(desk: settings, files: HelperStateFile(data: paths.baseDirectory), logger: logger)
        } catch {
            // Unreadable settings must not keep the helper out of service: launchd
            // restarts a failed start forever, and the log would stay empty because
            // nothing past this point runs. Fall back to the defaults and say so.
            shared.set(settings: shared.settings().taking(await settings.values))
            // Nothing is known to be owed, and the file it could not read stays
            // till there is something to write.
            settingLocks.owed = []
            await confirmLocks(to: settings)
            try? logger.log(level: .error, event: "runtime.settings.unreadable", fields: [
                "component": .string("runtime"),
                "status": .string("defaulted"),
            ])
        }
        await settings.onMove { [weak self] keys, values in await self?.settingsMoved(keys, values) }
        codexThreadMemory = CodexThreadMemory(
            threads: CodexThreadMemory.load(from: Self.codexThreadsURL(in: paths.baseDirectory))
        )
        sessionContextBook = SessionContextBook.load(from: Self.sessionContextURL(in: paths.baseDirectory))
        sessionContextBook.forget(outrunBy: { [writes = dependencies.conversationWrites] in
            writes.lastWritten(ofClaude: $0)
        })
        sessionLimitsBook = SessionLimitsBook.load(from: Self.sessionLimitsURL(in: paths.baseDirectory))
        codexRateLimitBook = CodexRateLimitBook.load(from: Self.codexLimitsURL(in: paths.baseDirectory))
        limitCallBook = LimitCallBook.load(from: Self.limitCallsURL(in: paths.baseDirectory))
        readUpdateMemory(in: paths.baseDirectory, logger: logger)
        let bridge = paths.binURL.appendingPathComponent("saqlume-hook")
        #if os(Linux)
        // One file and the links of its roles (task 110): the bridge is the
        // installed program's link, and there is nothing to copy. A case
        // that hands its own source keeps the copying arrangement it tests.
        let source = dependencies.embeddedHookURL ?? bridge
        #else
        let source = dependencies.embeddedHookURL
            ?? bundle.bundleURL.appendingPathComponent("Contents/Resources/bin/saqlume-hook")
        #endif
        let hookManager = source == bridge
            ? StableHookManager(
                bridgeURL: bridge, roleLinks: true,
                editor: dependencies.hookEditor, prewarm: dependencies.hookPrewarm)
            : StableHookManager(
                sourceURL: source, destinationURL: bridge,
                editor: dependencies.hookEditor, prewarm: dependencies.hookPrewarm)
        foundation = RuntimeFoundation(
            paths: paths,
            logger: logger,
            settings: settings,
            hookManager: hookManager,
            exporter: DiagnosticExporter(
                logsDirectory: paths.logsURL,
                settings: { [shared] in shared.settings() },
                integrity: { [shared] in shared.integrity() },
                snapshot: { [shared] in shared.snapshot() }
            )
        )
        await settings.follow([.summaryKept]) { [sessionSummaries, sessionConversations, dependencies] in
            let span = $0.seconds(.summaryKept, per: SettingValues.day)
            sessionSummaries.keep(for: span, now: dependencies.clock())
            sessionConversations.keep(for: span, now: dependencies.clock())
        }
        if initializeHooks, let foundation {
            initialHookSetup = InitialHookSetup.start(
                in: paths.baseDirectory, manager: foundation.hookManager, logger: logger
            )
        } else if dependencies.installsHooksOnFirstLaunch, !isNewInstallation, let foundation {
            // The same permission and the same task: a copy on temporary data
            // publishes nothing, and everything that waits for the first
            // setup waits for this.
            initialHookSetup = InitialHookSetup.mend(
                manager: foundation.hookManager, folders: agentFolders, logger: logger)
        }
        if dependencies.installsHooksOnFirstLaunch {
            bridgeSource = (source, BridgeSourceStamp(at: source))
        }
        try? logger.log(level: .info, event: "runtime.paths.ready", fields: [
            "component": .string("runtime"), "status": .string("ready"),
        ])
    }

    func startPersistence() async throws {
        let mode = await databaseRecovery.openOrQuarantine(
            at: try requireFoundation().paths.databaseURL
        )
        store = RuntimeStore(persistence: mode, incidents: IncidentCoordinator(repository: mode))
        let kind = await mode.backendKind()
        shared.set(integrity: DiagnosticIntegrityResult(
            status: kind == .persistent ? .ok : .boundedMemory
        ))
        // Stop control needs nothing but persistence and the session registry, and
        // five IPC routes require it. Creating it here, rather than from whichever
        // caller happens to run first, makes its readiness follow the stage order
        // instead of the race between a sampling tick and the first request.
        ensureStopCoordinator()
        await restoreDescendantMembership(from: mode)
        await restoreClaudeRowConversations(from: mode)
        await restoreCodexWindowThreads(from: mode)
        await restoreTrackerProjects(from: mode)
        await readTrackerDirectory()
        await readRoutineTasks()
        await restoreRateLimits(from: mode)
        await readReviewTasks()
        await startDeviceLeases(in: mode, journal: mode)
        // Short here: nothing answers before the start is over.
        await runRetentionCycle(within: 2)
        recoveryTask = Task { [weak self] in await self?.persistenceRecoveryLoop() }
        retentionTask = Task { [weak self] in await self?.retentionLoop() }
        updateTask = Task { [weak self] in await self?.updateLoop() }
    }

    func startSessions() throws {
        sessions = dependencies.makeSessionTracker(baseDirectory)
        sessions?.recall(keptEpisodes.episodes)
    }

    func startSleep() throws {
        sleepController = dependencies.makeSleepController()
        applySleep(activeAgentCount: 0)
    }

    func startIPC() async throws {
        let router = RequestRouter(
            runtimeHandler: self,
            builtAt: dependencies.builtAt(),
            // The same key the update check reads, from the same bundle: one
            // number for the helper and the application, because they ship
            // together.
            version: HelperVersion.of(bundle)
        )
        let server = dependencies.makeIPCServer(try requireFoundation().paths.socketURL, router)
        // Before the socket listens: its routes come through it alone.
        await startLoadDesk()
        try await server.start()
        trackerState.stopped = false
        socket = RuntimeSocket(
            router: router,
            server: server,
            appCalls: AppCallBroker(publish: { await router.publishAppCall($0) })
        )
        startPrivacyPrompts()
    }

    func startSampling() throws {
        guard samplingTask == nil, store != nil, sessions != nil else {
            throw LiveHelperDaemonError.stageUnavailable
        }
        samplingTask = Task { [weak self] in
            await self?.samplingLoop()
        }
    }

    func stopIPC() async throws {
        // Hook queries may be waiting for setup. Finish it before the bounded
        // client drain, whose cancellation cannot interrupt a detached task.
        // A bridge still waiting to settle is given up instead: the helper
        // that starts next mends it.
        initialHookSetup?.cancel()
        await initialHookSetup?.value
        await stopPrivacyPrompts()
        // Before it: every connection ends with the socket, and a run woken
        // then would go on without its place (task 152).
        await loadDeskWiring.freezer?.close()
        var failure: (any Error)?
        do {
            try await socket?.server.stop()
            socket = nil
        } catch {
            failure = error
        }
        // After the socket, whatever its stop threw: the connections it
        // drained have left the desk by then.
        await stopLoadDesk()
        // The tracker's routes come through the socket, so its watches end
        // with it, a socket that failed to stop included: a started watch is
        // freed by nothing else.
        await stopTrackers()
        if let failure { throw failure }
    }

    func stopSampling() async {
        await supervisor.stopAccepting()
        await deviceLeaseState.closeListing()?.value
        samplingTask?.cancel()
        await samplingTask?.value
        samplingTask = nil
    }

    /// Input drain stops the sampling loop while the tracker still holds the last
    /// hook events and process state that never reached persistence. One final
    /// reconciliation folds them in. The supervisor already stopped accepting, so
    /// this pass queues no new host sample and evaluates no new rules.
    func flushSampling() async {
        await sampleOnce()
        await flushWorkers()
    }

    func flushWorkers() async {
        await persistenceDrainTask?.value
        await ruleDrainTask?.value
        await drainPersistence()
        await drainRules()
        try? await store?.incidents.flushPendingPersistence()
        await stopCoordinator?.flushPendingFinalizations()
    }

    func flushPersistence() async {
        await flushWorkers()
    }

    func shutdownPersistence() async {
        retentionTask?.cancel()
        await retentionTask?.value
        retentionTask = nil
        recoveryTask?.cancel()
        await recoveryTask?.value
        recoveryTask = nil
        await stopUpdates()
        stopDeviceLeases()
        await store?.persistence.shutdown()
        store = nil
    }

    func shutdownSleep() {
        // Not a debounced release: an orderly exit is the only chance there is to
        // put the lid hold down, because the kernel keeps it after the process
        // that set it is gone. A stop, not the decision's release: Linux's
        // holder puts a shut machine to sleep on that (task 113).
        sleepController?.stop()
        lastSleepIntent = .none
        shared.set(sleepState: .notHolding)
        sleepController = nil
    }

    func shutdownPaths() async {
        initialHookSetup?.cancel()
        await initialHookSetup?.value
        initialHookSetup = nil
        // Past the cycle and the socket: no command begins after it.
        // Both at once: the window waits for the helper to go.
        let reviews = isStoppingForUninstall ? trackerState.review : nil
        async let reviewsStopped: Void? = reviews?.stopAll()
        await removedDesk?.stopAll()
        await reviewsStopped
        removedDesk = nil
        if !isStoppingForUninstall {
            try? foundation?.logger.log(level: .info, event: "runtime.shutdown", fields: [
                "component": .string("runtime"), "status": .string("stopped"),
            ])
        }
        foundation = nil
    }

    /// A release that fails leaves the assertion in place and the Mac awake, and the
    /// only record of it used to be a field nobody read.
    func applySleep(activeAgentCount: Int) {
        guard let sleepController else { return }
        let chosen = shared.settings()
        let now = dependencies.clock()
        if dependencies.clamshellState.isClosed() ?? true {
            if lidClosedSince == nil { lidClosedSince = now }
        } else {
            // The one thing that gives the budget back.
            lidClosedSince = nil
        }
        // Read once and shared with the rule below: two readings of a charge that
        // is falling are two different numbers.
        let battery = dependencies.batteryReading()
        let thermal = dependencies.thermalLevel()
        lastSleepThermal = thermal
        lastSleepBattery = battery
        // Zero is the owner asking for no limit; the decision would rather be
        // handed the absence than the encoding of it.
        let limit = chosen.lidHoldTimeLimitSeconds > 0 ? chosen.lidHoldTimeLimitSeconds : nil
        let release = Double(tuned[.lidReleaseCharge])
        let intent = SleepDecision.decide(
            SleepInputs(
                mode: chosen.sleepMode,
                activeAgentCount: activeAgentCount,
                lidHoldEnabled: chosen.lidHoldEnabled,
                thermal: thermal,
                battery: battery,
                batteryUnreadable: battery == nil && dependencies.batteryUnreadable(),
                closedLidFor: lidClosedSince.map { now.timeIntervalSince($0) },
                lidTimeLimit: limit,
                awayRunWants: lastAwayRunWants || lastReviewGoing,
                releasePercent: lidReleaseNow(release, battery: battery, at: now),
                resumePercent: Double(tuned[.lidResumeCharge])
            ),
            previous: lastSleepIntent
        )
        lastSleepIntent = intent
        // Off the wall to on it, and only that way round: pulling the charger
        // out takes no assertion of anyone's, so `powerd` never revisits the lid
        // over it — measured twice on 2026-09-17, four quiet minutes each.
        let wallPower = battery?.isOnWallPower
        if lastWallPower == false, wallPower == true { wallPowerAttachPending = true }
        if let wallPower { lastWallPower = wallPower }
        // Applied before the rule input is built, because the warning about the
        // charger has to know whether this cycle's hold is the firm kind. The
        // charger latch above stays where it is: it is cleared once the rules
        // have read it, and moving it cost a rule that could never fire
        // (2026-09-17).
        var firmness: LidHoldFirmness?
        // A cycle that does not apply keeps the holder's last word.
        var releaseSleeps = shared.sleepState().lidReleaseSleeps
        // Every run decides before its first scan, and in the agents-only mode
        // that uncounted zero asks for a release. The release waits five
        // seconds; a first scan has taken longer, and a helper restarted under
        // a closed lid let its predecessor's hold go with the agents still at
        // work (`tool/sleep_model/`, world `slow_scan`). So the hold stays as it
        // stands until a scan has counted. With monitoring off nobody is
        // counted by choice, and the zero is the answer.
        let uncounted = chosen.monitoringEnabled && !hasCountedAgents
        if !(uncounted && intent.releaseMayWait) {
            do {
                let state = try sleepController.apply(intent: intent)
                firmness = state.lidHoldFirmness
                releaseSleeps = state.lidReleaseSleeps
                record(sleepState: state)
            } catch {
                logFailure(component: "sleep", operation: "apply", error: error)
            }
        }
        lastLidHold = LidHoldRuleInput(
            isHoldingLid: intent.holdLid,
            refusal: intent.lidRefusal,
            lidIsClosed: lidClosedSince != nil,
            battery: battery,
            closedLidFor: lidClosedSince.map { now.timeIntervalSince($0) },
            lidTimeLimit: limit,
            // logind's hold is firm by itself, refused or not: the charger
            // breaks nothing on Linux, and the Mac's warning of it is not
            // Linux's to give (task 113).
            holdIsFirm: firmness == .firm || sleepController.lidHoldFirmAlone,
            wallPowerJustAttached: wallPowerAttachPending,
            releaseSleeps: releaseSleeps,
            closedLidSleeps: sleepController.closedLidSleeps ?? true,
            releasePercent: release
        )
    }

    /// The charge the lid is let go at in this cycle: the one in force, or for
    /// two minutes the one before it (`LidReleaseGrace`).
    private func lidReleaseNow(_ release: Double, battery: BatteryReading?, at now: Date) -> Double {
        guard let grace = lidReleaseGrace else { return release }
        if now < grace.until, lidClosedSince != nil, let battery, !battery.isCharging, battery.percent < release {
            return min(grace.percent, release)
        }
        lidReleaseGrace = nil
        return release
    }

    /// Whether a shut lid held now would be let go for its charge as soon as
    /// the mark is `percent`.
    func lidWouldGo(at percent: Int) -> Bool {
        guard let lid = lastLidHold, lid.holdingShut, let battery = lid.battery, !battery.isCharging else { return false }
        return battery.percent < Double(percent)
    }

    /// The mark the lid is let go at moves. Raised above the charge of a lid
    /// that is held shut, it lets go in two minutes: the alert comes first, and
    /// the owner may put it back.
    func moveLidRelease(from old: Int, to new: Int, at now: Date) {
        guard old < new, lidWouldGo(at: new), !lidWouldGo(at: old) else { return }
        lidReleaseGrace = LidReleaseGrace(until: now.addingTimeInterval(LidReleaseGrace.span), percent: Double(old))
    }

    /// Keep the state where the panel can see it, and journal a failure once
    /// rather than on every sampling cycle for as long as it lasts.
    private func record(sleepState state: SleepState) {
        let previous = shared.sleepState()
        shared.set(sleepState: state)
        if state.lidRefusal == .unsupported, previous.lidRefusal != .unsupported {
            logFailure(component: "sleep", operation: "lidHold")
        }
        if let error = state.lastError, error != previous.lastError {
            // Deliberately without a reason: the sleep controller keeps its
            // last error as a free-form description rather than a typed
            // error, so there is no short safe form to name here. Giving it
            // one is its own change.
            logFailure(component: "sleep", operation: "release")
        }
        if state.lidHoldFirmness != previous.lidHoldFirmness {
            // A fragile hold is not a breakage — it is what every machine had
            // before the grant existed — but it is the first thing worth
            // knowing when a lid hold ends in a sleep, so it goes in on the
            // change rather than on every cycle.
            try? foundation?.logger.log(
                level: state.lidHoldFirmness == .firm ? .info : .warning,
                event: "runtime.sleep.lid_firmness",
                fields: [
                    "component": .string("sleep"),
                    "operation": .string("lidFirmness"),
                    "status": .string(state.lidHoldFirmness?.rawValue ?? "not_holding"),
                ]
            )
        }
    }

    func logFailure(component: String, operation: String, error: Error? = nil) {
        var fields: [String: DiagnosticLogValue] = [
            "component": .string(component), "operation": .string(operation),
            "status": .string("failed"),
        ]
        if let error {
            fields["reason"] = .string(Self.diagnosticReason(for: error))
        }
        try? foundation?.logger.log(
            level: .error,
            event: "runtime.operation.failed",
            fields: fields
        )
    }

    /// An error that has not been given a safe short form is named by its type
    /// alone. Half a reason beats none, and none is what the journal used to
    /// carry.
    static func diagnosticReason(for error: Error) -> String {
        (error as? DiagnosticallyNameable)?.diagnosticReason
            ?? String(describing: type(of: error))
    }

    static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    static func byteCount(_ bytes: UInt64) -> String {
        "\(bytes) bytes"
    }
}

/// The executable of the app the helper ships in: the one beside the helper's
/// own in `Contents/MacOS`, by the bundle's `CFBundleExecutable`.
///
/// Asked of the kernel rather than of `Bundle.main`: launchd starts the helper
/// by the relative path `Contents/MacOS/SaqlumeHelper`, and on 2026-10-19 the
/// main bundle's executable matched no console's parent.
///
/// On Linux the helper lies in its own folder, not inside the window's
/// build: the window names its program installing the helper
/// (`install --window`), and the helper reads it off `places.json` (task 111).
func consoleApplicationExecutable() -> String? {
    #if os(Linux)
    return HelperPlaces.current.window
    #else
    guard let (macOS, plist) = consoleApplicationInfo(),
          let name = plist["CFBundleExecutable"] as? String else { return nil }
    return macOS.appendingPathComponent(name).path
    #endif
}

/// Where the app keeps the help on Saqlume (task 624): `Resources/help` of the
/// bundle, put there by `scripts/build_native.sh`; on Linux `data/help` beside
/// the window's program, by `linux/CMakeLists.txt`.
func consoleApplicationHelpFolder() -> URL? {
    #if os(Linux)
    return HelperPlaces.current.window.map {
        URL(fileURLWithPath: $0).deletingLastPathComponent().appendingPathComponent("data/help", isDirectory: true)
    }
    #else
    return consoleApplicationInfo()?.macOS.deletingLastPathComponent()
        .appendingPathComponent("Resources/help", isDirectory: true)
    #endif
}

/// The bundle identifier of the app the helper ships in, the name macOS asks
/// its privacy questions in when one of the app's consoles started the asker.
///
/// Read off the bundle's `Info.plist` by the kernel's path, for the reason
/// `consoleApplicationExecutable` gives: `Bundle.main` of a helper launchd
/// starts by a relative path is not to be trusted to be the app's.
func consoleApplicationIdentifier() -> String? {
    consoleApplicationInfo()?.plist["CFBundleIdentifier"] as? String
}

/// `Contents/MacOS` of the app the helper ships in, and the app's `Info.plist`.
private func consoleApplicationInfo() -> (macOS: URL, plist: NSDictionary)? {
    #if os(macOS)
    var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
    guard proc_pidpath(getpid(), &buffer, UInt32(buffer.count)) > 0 else { return nil }
    let macOS = URL(fileURLWithPath: String(cString: buffer)).deletingLastPathComponent()
    let info = macOS.deletingLastPathComponent().appendingPathComponent("Info.plist")
    guard let plist = NSDictionary(contentsOf: info) else { return nil }
    return (macOS, plist)
    #else
    // Linux ships no app bundle yet: task 110.
    return nil
    #endif
}
