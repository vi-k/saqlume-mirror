import Foundation
import XCTest
@testable import SaqlumeCore

func assertThrowsAsync(_ expression: () async throws -> Void) async throws {
    do {
        try await expression()
        XCTFail("Expected an error")
    } catch {}
}

/// One assembled, running daemon, shared by every end-to-end case.
///
/// The three end-to-end files each grew a private copy of this: their own noop IPC
/// server, their own sleep controller, their own process provider, their own
/// temporary root, their own Telegram doubles. A new end-to-end case therefore cost
/// a fixture, and that is why the roof of the suite stayed thin while the layer
/// under it grew. Here a new case costs a dozen lines.
final class DaemonFixture: @unchecked Sendable {
    let root: URL
    let events: FixtureEventLog
    let clock: FixtureClock
    let credentials: FixtureCredentialStore
    let telegram: FixtureTelegramFactory
    let hookEditor: FixtureHookEditor
    let processProvider: FixtureProcessProvider
    /// What the machine's own processes look like to this case. Empty unless a case
    /// says otherwise.
    let systemProcesses = FixtureSystemProcessListing()
    /// Whom a case asks about releases: nobody, and no minute ever passes,
    /// unless it says otherwise.
    var releases = ReleaseSource(
        checker: UnaskedReleaseChecker(), feedURL: { _ in nil }, version: { _ in "0.6.0" },
        sleep: { _ in try await Task.sleep(for: .seconds(3_600)) })
    /// Every signal a confirmed stop sent, in order. A case about stopping asserts
    /// on this rather than on the machine it runs on.
    let stopSignals: FixtureStopSignalSender
    /// The adb server a case talks to. Port 1, where nothing listens, so a case
    /// that said nothing about phones cannot reach the server on the machine
    /// running the tests — nor the phone attached to it.
    var adbServerPort: UInt16 = 1
    /// No AVDs and no emulators unless a case hands in its own.
    var virtualDevices: VirtualDevices = .none

    /// The `usbmuxd` a case talks to. A path with no socket on it, so a case
    /// that said nothing about iOS cannot reach the daemon of the machine
    /// running the tests — nor the iPhone plugged into it.
    var iosSocketPath = "/nonexistent/saqlume-usbmuxd"
    /// A Mac without Xcode unless a case says otherwise: nothing in a test may
    /// ask the CoreDevice of the machine running it.
    var coreDevice = CoreDeviceActions.absent
    /// Turns off nothing of the machine running the tests.
    var deviceShutter = DeviceShutter { _ in throw DeviceShutter.Failure.stillRunning }

    /// Who stops the turns of codex threads: none unless a case says, so no
    /// case speaks to the codex of the machine running it.
    var codexTurns: (any CodexTurnStopping)?

    /// What the recognizer makes of a run's arguments. The shipped reader by
    /// default, which finds nothing of these made-up processes and so calls
    /// every one of them a session; a case about a service says which is one.
    var argumentClassifier: (any EphemeralArgumentClassifying)?

    /// What a process was started with, for a case about the login it signs in
    /// with. The shipped reader by default, which finds nothing of these
    /// made-up processes.
    var argumentReader: (any EphemeralArgumentReading)?

    /// What Claude Code's jobs directory holds for this case. Empty unless a
    /// case says otherwise, so no case reads the jobs of the machine running it.
    let claudeJobs = FixtureClaudeJobReader()

    /// What codex's table and index say of its threads for this case. Empty
    /// unless a case says otherwise, so no case reads the codex of the
    /// machine running it.
    let codexThreads = FixtureCodexThreads()

    /// What a session file says when the helper reads it for a question rather
    /// than for a cycle. Empty unless a case says otherwise.
    let sessionFiles = FixtureSessionFiles()

    /// Who answers a poll of the limits: nobody unless a case says otherwise,
    /// so no case starts the `claude` of the machine running it.
    let limits = FixtureLimits()

    /// The agents' servers, which answer nobody unless a case says otherwise,
    /// so no case goes to the network.
    let resumeServers = FixtureResumeServers()

    /// The commands the owner ran with `!` in the sessions of this case. None
    /// unless a case says otherwise, so no case reads the conversations of the
    /// machine running it.
    let ownerCommands = FixtureOwnerCommands()

    /// The errors the turns of this case's codex threads ended on. None
    /// unless a case says otherwise, so no case reads the conversations of
    /// the machine running it.
    let codexTurnFailures = FixtureCodexTurnFailures()
    let compactionEnds = FixtureCompactionEnds()

    /// What the files of this case's codex threads last said of tokens and
    /// limits. None unless a case says otherwise, so no case reads the
    /// conversations of the machine running it.
    let codexTokenCounts = FixtureCodexTokenCounts()

    /// When the conversations of this case were last written. None unless a
    /// case says otherwise, so no case reads the conversations of the machine
    /// running it.
    let conversationWrites = FixtureConversationWrites()

    /// How long an event of the tracker the window answered with waits for
    /// the window's word that it printed it before the helper tells it
    /// itself. None unless a case says otherwise: an event is told at once
    /// and not given to the window, as the cases from before the window
    /// printed them expect.
    var trackerEventPatience: Duration = .zero
    /// The zone a tracker's desk writes its feed's times in; the machine's
    /// unless a case gives another (task 163).
    var timeZone: TimeZone = .current

    /// The files of the load desk's places: a folder of the case's own by
    /// default, never the file queue of the machine running it.
    var loadPlaceFiles: (any LoadPlaceFiles)?

    /// The folder of the projects' queues' places: the case's own by default.
    var queuePlacesRoot: String?

    /// The processor times of heavy runs and the desk's holders: none unless
    /// a case says otherwise, so no case asks the kernel about its made-up
    /// pids, which belong to whoever holds them on the machine running it.
    var runTimes: (any RunTimeReading)?

    /// The files the made-up processes have open, by vnode: none unless a
    /// case says otherwise.
    var openFileIDs: (any OpenFileIDReading)?

    /// The loopback sockets of the made-up processes: none unless a case
    /// says otherwise.
    var localConnections: (any LocalConnectionReading)?

    /// The signals of paused runs (task 152), over the made-up processes.
    let runHands: FixtureRunHands
    /// The kernel's signals instead: for a case whose commands are real.
    var liveRunHands = false

    /// The app's binary, by which the helper knows a caller as the window.
    var windowExecutable: String? = DaemonFixture.windowPath
    static let windowPath = "/Applications/Saqlume.app/Contents/MacOS/saqlume"

    /// The prompts macOS shows in the app's name, for this case: none unless
    /// a case says otherwise, so no case reads the log of the machine running
    /// it.
    var privacyPrompts: any PrivacyPromptSource = NoPrivacyPrompts()
    static let appIdentifier = "com.saqlume.Saqlume"

    /// The command lines a case gives its processes, by pid; none otherwise.
    var commandLines: [Int32: [String]] = [:]

    /// What a process says in its own session file, for a case with two that
    /// say different things: a window and the background session it sent
    /// away. A process not named here says `sessionMetadata`.
    var sessionMetadataByPID: [Int32: AgentSessionMetadata] = [:]

    /// What a process says in its session file from now on, ahead of
    /// `sessionMetadataByPID`: for a case where the same process comes to
    /// name another session, as `/clear` and `/resume` make Claude Code do.
    let sessionMetadataNow = FixtureSessionFiles()

    /// What files each made-up process has open, for the census of who holds
    /// the pseudo-terminals. Nothing unless a case says otherwise: the pids
    /// are invented, and the kernel would answer about whoever really holds
    /// them on the machine running the case.
    let openFiles = FixtureOpenFiles()

    /// Whether the signatures of the agents' executables are validated yet.
    /// Yes unless a case says otherwise: a helper that has just come up hashes
    /// each one off the cycle, and until then every process of it is unsettled.
    let signatures = FixtureSignatures()

    private let host: FixtureHostConditions
    private let sessionMetadata: AgentSessionMetadata?
    private let preferredLanguages: [String]
    private let composesItsOwnTelegramSessions: Bool
    private let settings: Settings
    private let bootSettings: Settings
    private let hookPrewarm: StableHookManager.Prewarm
    private let makeIPCServer: LiveHelperDaemonDependencies.IPCServerFactory
    private let databaseRecovery: DatabaseRecovery?
    private let makeSleepController: @Sendable (FixtureEventLog) -> any SleepControlling
    let clamshell: FixtureClamshell
    let battery: FixtureBattery
    let lidDisplayState: LidDisplayState?
    let nameService: FixtureNameService
    let clamshellFacts: FixtureClamshellFacts
    /// Whether the owner is at the Mac (task 152): at it by default, as no
    /// fact says otherwise.
    let presence = FixturePresence()
    private let retentionSleep: @Sendable (TimeInterval) async throws -> Void
    private let slowCycleThreshold: Duration
    private let helperStallThreshold: TimeInterval
    private let lowPowerMode: Bool?
    /// The machine the settings are bounded by: of `processorCount` cores,
    /// whatever the one running the case has. CI's Mac has three.
    let settingHost: SettingHost
    /// Whether the window starts commands as itself: the Mac's way, on
    /// Linux too, for the cases of the run routes; one of Linux's sets it
    /// false (task 111).
    var windowStartsRuns = true
    /// Whether the owner picks each picture of the screen in the desktop's
    /// dialog: the Mac's way, on Linux too, for the capture cases; one of
    /// Linux's sets it true (task 112).
    var ownerChoosesCaptures = false
    /// Opens once the sampling loop has taken its first pass and parked in its sleep.
    ///
    /// The loop samples before it sleeps, and in a fixture that pass draws from the
    /// same finite list of process scans a case drives by hand. A case that started
    /// while the pass was still pending lost a scan to it and every later cycle
    /// shifted by one, which read as a session ending five seconds early — once in
    /// twelve runs under load, and repeatedly on CI.
    ///
    /// One for each daemon made, the last one's here: a single gate for the
    /// fixture stood open from the first helper, and a second helper of the
    /// same fixture was not waited for at all.
    private var samplingParked: FixtureGate {
        parkedLock.withLock { lastParked }
    }
    private let parkedLock = NSLock()
    private var lastParked = FixtureGate()

    /// - Parameters:
    ///   - host: what the machine looks like to every sampling cycle. The host rules
    ///     read exactly these fields, so a rule is triggered by naming its condition
    ///     rather than by reaching into the daemon.
    ///   - processes: successive process lists, one per sampling cycle. The last one
    ///     repeats, so a fixture that never changes needs a single entry.
    init(
        /// Passed in when a double has to exist before the fixture does — the hook
        /// prewarm is built first and writes into this same log.
        events: FixtureEventLog = FixtureEventLog(),
        /// Passed in for the same reason as the log: a database recovery built on this
        /// clock has to exist before the fixture does.
        clock: FixtureClock = FixtureClock(Date(timeIntervalSince1970: 2_000_000_000)),
        settings: Settings = Settings(
            sleepMode: .off,
            monitoringEnabled: true,
            telegramEnabled: true
        ),
        host: FixtureHostConditions = FixtureHostConditions(),
        processes: [[ProcessSnapshot]] = [[]],
        /// What the agent publishes about itself in its own session file, when a
        /// case needs a session that is waiting without a hook having said so.
        /// That is the ordinary shape of a wait: a session waits before it
        /// speaks.
        sessionMetadata: AgentSessionMetadata? = nil,
        /// How many cores the machine in this case has. Shares in the snapshots are
        /// against this number, and the agent rules convert back through it.
        processorCount: Int = 8,
        databaseRecovery: DatabaseRecovery? = nil,
        /// Contents of the executable the daemon publishes to its stable path. Cases
        /// about hook installation need a real file with real permissions; the rest
        /// never look at it.
        embeddedHookSource: String? = nil,
        installedVendors: Set<AgentVendor> = [],
        hookPrewarm: @escaping StableHookManager.Prewarm = { _ in 0 },
        /// Whether a signalled process actually goes. A tree that ignores every
        /// signal is the difference between a stop reported as done and one
        /// reported as partial, and only a case that says so gets the second.
        signalsRetireProcesses: Bool = true,
        /// Whether the daemon composes its own Telegram session out of a token
        /// rather than being handed one. Only a case about that composition wants
        /// it: every other case would then be talking to the real Bot API.
        composesItsOwnTelegramSessions: Bool = false,
        /// The socket is not part of most cases, so it is a noop unless a case wants
        /// to hold on to the router the daemon built.
        makeIPCServer: @escaping LiveHelperDaemonDependencies.IPCServerFactory = { _, _ in
            FixtureNoopIPCServer()
        },
        // The controller is built from the fixture's own log so sleep decisions land
        // in the same place ownership and delivery do; a case that needs a refusing
        // controller passes its own.
        sleepController: @escaping @Sendable (FixtureEventLog) -> any SleepControlling = {
            FixtureSleepController(events: $0)
        },
        /// The lid, which the real reader would take from the machine running
        /// the case. Open by default: a shut one spends the hold's time budget.
        clamshell: FixtureClamshell = FixtureClamshell(),
        /// The charge, which the real provider would take from the machine running
        /// the case — and did, until a rule started judging it. Full and on the
        /// mains by default, so no case opens the lid-hold rule by accident and no
        /// case depends on how charged the Mac running it happens to be.
        battery: FixtureBattery = FixtureBattery(),
        lidDisplayState: LidDisplayState? = nil,
        nameService: FixtureNameService = FixtureNameService(),
        clamshellFacts: FixtureClamshellFacts = FixtureClamshellFacts(),
        retentionSleep: @escaping @Sendable (TimeInterval) async throws -> Void = { _ in
            try await Task.sleep(for: .seconds(3_600))
        },
        /// What this machine says its owner reads. English by default so every
        /// case goes one language whatever the machine running it prefers; a case
        /// about the language says which one it wants.
        preferredLanguages: [String] = ["en-US"],
        /// How long a cycle may take before the journal names it. Zero only in
        /// a case about that note: a fixture cycle is quick.
        slowCycleThreshold: Duration = UnixSocketServer.defaultSlowRouteThreshold,
        /// Never, unless a case is about it: cases move the clock by minutes
        /// between two cycles to let a rule's wait pass, which the product's
        /// loop would have filled with turns every five seconds.
        helperStallThreshold: TimeInterval = .infinity,
        /// Off, so no case depends on the mode of the Mac running it.
        lowPowerMode: Bool? = false
    ) throws {
        root = URL(fileURLWithPath: testTemporaryRoot).appendingPathComponent(
            "df-\(UUID().uuidString.prefix(8))",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        self.events = events
        self.clock = clock
        self.preferredLanguages = preferredLanguages
        credentials = FixtureCredentialStore(events: events)
        telegram = FixtureTelegramFactory(events: events)
        hookEditor = FixtureHookEditor(events: events, installed: installedVendors)
        self.hookPrewarm = hookPrewarm
        self.makeIPCServer = makeIPCServer
        let provider = FixtureProcessProvider(processes, processorCount: processorCount)
        processProvider = provider
        runHands = FixtureRunHands(provider)
        stopSignals = FixtureStopSignalSender { pid in
            guard signalsRetireProcesses else { return }
            provider.retire(pid: pid)
        }
        self.composesItsOwnTelegramSessions = composesItsOwnTelegramSessions
        self.host = host
        self.sessionMetadata = sessionMetadata
        self.settings = settings
        self.databaseRecovery = databaseRecovery
        makeSleepController = sleepController
        self.clamshell = clamshell
        self.battery = battery
        self.lidDisplayState = lidDisplayState
        self.nameService = nameService
        self.clamshellFacts = clamshellFacts
        self.retentionSleep = retentionSleep
        self.slowCycleThreshold = slowCycleThreshold
        self.helperStallThreshold = helperStallThreshold
        self.lowPowerMode = lowPowerMode
        settingHost = SettingHost(cores: processorCount, memoryBytes: 16 << 30)
        // The loop takes one pass before it parks, and with monitoring on that pass
        // spends a process scan and evaluates the rules at a moment no case chose.
        // Booting with it off makes the pass a no-op; `start()` puts the settings the
        // case asked for back once the loop is parked.
        var bootSettings = settings
        bootSettings.monitoringEnabled = false
        self.bootSettings = bootSettings
        try JSONEncoder().encode(bootSettings).write(
            to: root.appendingPathComponent("settings.json"),
            options: [.atomic]
        )
        if let embeddedHookSource {
            try Data(embeddedHookSource.utf8).write(to: embeddedHookURL, options: [.atomic])
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755],
                ofItemAtPath: embeddedHookURL.path
            )
        }
    }

    var databaseURL: URL { root.appendingPathComponent("saqlume.sqlite3") }
    /// Where the help on Saqlume is read from: the repository's own READMEs.
    var helpFolder: URL? = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    var embeddedHookURL: URL { root.appendingPathComponent("embedded-hook") }

    /// The daemon this fixture composes, with none of its stages started.
    ///
    /// A route arriving before its stage has come up is the normal case rather than
    /// an exception — launchd starts the helper and the app connects when it likes —
    /// and a case about that answer needs a daemon that has not started.
    func makeDaemon(
        token: String? = nil,
        baseDirectory: URL? = nil,
        hookConfigurationEditor: (any HookConfigurationEditing)? = nil,
        installsHooksOnFirstLaunch: Bool = false
    ) async throws -> LiveHelperDaemon {
        if let token {
            try credentials.seed(token: token)
            try await credentials.setBinding(TelegramBinding(chatID: 1, senderUserID: 2))
        }
        events.reset()
        let parked = FixtureGate()
        parkedLock.withLock { lastParked = parked }
        let dependencies = LiveHelperDaemonDependencies(
            databaseRecovery: databaseRecovery ?? DatabaseRecovery(),
            hostSample: { [host, clock] in try host.sample(at: clock.now()) },
            processProvider: processProvider,
            systemProcesses: systemProcesses,
            processInvocations: argumentReader ?? DarwinEphemeralArgumentReader(),
            makeSessionTracker: { [sessionMetadata, sessionMetadataByPID, sessionMetadataNow, argumentClassifier, argumentReader, claudeJobs, signatures] _ in
                SessionTracker(
                    recognizer: AgentRecognizer(
                        pathResolver: FixturePathResolver(),
                        signatureProvider: FixtureSignatureProvider(signatures: signatures),
                        argumentClassifier: argumentClassifier ?? SubcommandArgumentClassifier()
                    ),
                    metadataReader: FixtureSessionMetadataReader(
                        metadata: sessionMetadata, byPID: sessionMetadataByPID,
                        now: sessionMetadataNow
                    ),
                    arguments: argumentReader ?? DarwinEphemeralArgumentReader(),
                    jobs: claudeJobs,
                    monitoredUID: getuid()
                )
            },
            claudeJobs: claudeJobs,
            codexThreads: codexThreads,
            sessionFiles: sessionFiles,
            ownerCommands: ownerCommands,
            codexTurnFailures: codexTurnFailures,
            compactionEnds: compactionEnds,
            codexTokenCounts: codexTokenCounts,
            conversationWrites: conversationWrites,
            windowExecutable: windowExecutable,
            privacyPrompts: privacyPrompts,
            appIdentifier: Self.appIdentifier,
            commandLines: FixtureCommandLines(lines: commandLines),
            makeSleepController: { [events, makeSleepController] in
                makeSleepController(events)
            },
            batteryReading: { [battery] in battery.read() },
            batteryUnreadable: { [battery] in battery.unreadable },
            lowPowerMode: { [lowPowerMode] in lowPowerMode },
            settingHost: settingHost,
            clamshellState: clamshell,
            lidDisplayReading: { [lidDisplayState] in lidDisplayState },
            nameService: nameService,
            ptyPool: { [host] in host.ptyPool },
            openFiles: { [openFiles] pid in openFiles.paths(of: pid) },
            clamshellFacts: clamshellFacts,
            presenceFacts: presence,
            codexTurns: codexTurns,
            embeddedHookURL: embeddedHookURL,
            helpFolder: { [helpFolder] in helpFolder },
            hookEditor: hookConfigurationEditor ?? hookEditor,
            // The cases' folders are temporary ones, which nobody is told of.
            agentFolderRules: { [root] in
                AgentFolderRules(home: root.appendingPathComponent("home"), data: $0, temporary: [])
            },
            hookPrewarm: hookPrewarm,
            installsHooksOnFirstLaunch: installsHooksOnFirstLaunch,
            bridgeSettleDelay: .zero,
            trackerEventPatience: trackerEventPatience,
            // The desk's watch looks ten times a second and hears no
            // events: the cases wait on the tracker, not on `fseventsd`,
            // which under load told a change after a case gave up (task
            // 253). Its events are TrackerWatchEventsTests'.
            trackerWatchEvents: false,
            trackerWatchEvery: 0.1,
            credentialStore: credentials,
            makeTelegramSession: composesItsOwnTelegramSessions ? nil : telegram.make,
            makeIPCServer: makeIPCServer,
            stopSignals: stopSignals,
            stopSleeper: FixtureStopSleeper(clock: clock),
            // The kernel knows nothing about these PIDs, and asking it would
            // reject the stop before the case begins. A tree answers with its
            // root's group the way a real session does: a child reports its
            // parent, a process started by launchd reports itself. A fixture
            // where every process was its own group made stopping a tree look
            // like stopping one process and orphaning the rest.
            stopProcessGroup: { [processProvider] pid in
                StopProcessGroupResult(groupID: processProvider.processGroup(of: pid), errorCode: 0)
            },
            loadPlaceFiles: loadPlaceFiles ?? DirectoryLoadPlaceFiles(
                directory: root.appendingPathComponent("check-slots").path),
            queuePlacesRoot: queuePlacesRoot ?? root.appendingPathComponent("queue-places").path,
            runTimes: runTimes ?? NoRunTimes(),
            openFileIDs: openFileIDs ?? NoOpenFileIDs(),
            localConnections: localConnections ?? NoLocalConnections(),
            runHands: liveRunHands ? .live : runHands.hands,
            clock: clock.now,
            timeZone: { [timeZone] in timeZone },
            monotonicClock: clock.monotonic,
            preferredLanguages: FixturePreferredLanguages(self.preferredLanguages),
            // No candidates at all: nothing in a test may start an adb server,
            // and a case that wants a launch hands in its own launcher. No
            // pause either: the server double answers at once, and a switch to
            // Wi-Fi would otherwise sleep half a second between its asks.
            adbActions: AdbActions(serverPort: adbServerPort, now: clock.now, pause: { _ in }),
            adbLauncher: AdbServerLauncher(candidates: []),
            virtualDevices: virtualDevices,
            iosActions: IosActions(socketPath: iosSocketPath),
            coreDevice: coreDevice,
            deviceShutter: deviceShutter,
            samplingSleep: { [parked] _ in
                await parked.open()
                try await Task.sleep(for: .seconds(3_600))
            },
            retentionSleep: retentionSleep,
            releases: releases,
            slowCycleThreshold: slowCycleThreshold,
            helperStallThreshold: helperStallThreshold,
            reviewCommands: QuietReviewCommands(root: root.appendingPathComponent("review-runs").path),
            limitsProbe: limits,
            resumeServers: resumeServers,
            windowStartsRuns: windowStartsRuns,
            ownerChoosesCaptures: ownerChoosesCaptures
        )
        return LiveHelperDaemon(
            baseDirectory: baseDirectory ?? root,
            termination: RuntimeTerminationSignal(),
            dependencies: dependencies
        )
    }

    /// Starts the daemon. Passing a token also seeds a Telegram binding, so the
    /// notification half of the pipeline is reachable; passing nil leaves Telegram
    /// unconfigured.
    /// - Parameter prepare: done to the daemon before it starts, so that its
    ///   first turn already finds what the case set up.
    func start(
        token: String? = nil,
        prepare: (LiveHelperDaemon) -> Void = { _ in }
    ) async throws -> RunningDaemon {
        let daemon = try await makeDaemon(token: token)
        prepare(daemon)
        let runtime = HelperRuntime(components: await daemon.components())
        try await runtime.start()
        // A minute, and said: the five seconds this waited once ran out
        // silently under load, and the loop's first turn came in the middle of
        // the case that thought it had passed.
        if !(await waitForSamplingParked(timeout: 60)) {
            XCTFail("the helper's sampling loop never took its first turn")
        }
        // Only when the daemon actually read the file this fixture wrote. A case that
        // makes the file unreadable is asserting on the defaults the helper falls back
        // to, and those are not ours to overwrite.
        var read = await daemon.shared.settings()
        let telegramOn = read.telegramEnabled
        // Off while there is no token for it.
        read.telegramEnabled = bootSettings.telegramEnabled
        if read == bootSettings {
            read.telegramEnabled = telegramOn
            read.monitoringEnabled = settings.monitoringEnabled
            await daemon.shared.set(settings: read)
            try await daemon.persist(settings: read)
            if settings.monitoringEnabled {
                try await daemon.forgetBootLine(of: "agents.watch", in: root)
            }
        }
        // Applying the sleep mode is part of starting, and it lands in the same log
        // the ownership assertions read.
        events.remove("sleep:off")
        return RunningDaemon(daemon: daemon, runtime: runtime)
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }

    /// True once the outbox is empty. The delivery event is recorded inside accept
    /// and the acknowledgement is written after it returns, so reading the table
    /// straight after a sampling cycle is a race.
    func drainedOutbox() async -> Bool {
        guard let connection = try? SQLiteConnection(at: databaseURL) else { return false }
        defer { Task { await connection.close() } }
        return await Self.poll {
            let count = try? await connection.intScalar(
                "SELECT COUNT(*) FROM rule_transition_outbox"
            )
            return count == 0
        }
    }

    /// Waits on a condition rather than on a count of yields. A tight `Task.yield()`
    /// loop is not a wait: with other work in flight it can spin through thousands of
    /// turns in microseconds while the task it is waiting for never runs, which is a
    /// failure that only appears under load.
    /// True once a daemon made of this fixture took its sampling loop's first
    /// turn and went to sleep. That turn also looks at the bundle's bridge:
    /// a case that changes the bridge before it would have the loop publish
    /// the change on its own, whenever load lets it run.
    func waitForSamplingParked(timeout: TimeInterval = 5) async -> Bool {
        await Self.poll(timeout: timeout) { await samplingParked.isOpen() }
    }

    static func poll(
        timeout: TimeInterval = 5,
        until condition: () async -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(timeout)
        while ContinuousClock.now < deadline {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(1))
        }
        return await condition()
    }

    /// True once the named rule has an incident. The rule drain runs on its own task,
    /// so reading the table straight after a sampling cycle sees the state before the
    /// evaluation, and an empty outbox at that moment means "not yet", not "nothing to
    /// deliver".
    func waitForIncident(ruleID: String) async -> Bool {
        guard let connection = try? SQLiteConnection(at: databaseURL) else { return false }
        defer { Task { await connection.close() } }
        return await Self.poll {
            let ids = try? await connection.textColumn(
                "SELECT rule_id FROM incidents WHERE rule_id = ?",
                parameters: [.text(ruleID)]
            )
            return ids?.isEmpty == false
        }
    }

    /// How many transitions the outbox is holding right now. A case about an
    /// unreachable channel needs the count itself, not only that it reached zero.
    func outboxCount() async -> Int {
        await rowCountIfReadable(in: "rule_transition_outbox")
    }

    func rowCount(in table: String) async throws -> Int {
        let connection = try SQLiteConnection(at: databaseURL)
        defer { Task { await connection.close() } }
        return Int(try await connection.intScalar("SELECT COUNT(*) FROM \(table)") ?? 0)
    }

    private func rowCountIfReadable(in table: String) async -> Int {
        (try? await rowCount(in: table)) ?? 0
    }

    func openIncidentRuleIDs() async throws -> [String] {
        let connection = try SQLiteConnection(at: databaseURL)
        defer { Task { await connection.close() } }
        return try await connection.textColumn("SELECT rule_id FROM incidents ORDER BY rule_id")
    }
}

struct RunningDaemon {
    let daemon: LiveHelperDaemon
    let runtime: HelperRuntime
}

/// The machine as every sampling cycle sees it. Each host rule reads one of these
/// fields, so a rule is named by the condition that triggers it.
/// A one-shot gate: opens once and every wait after that returns at once.
actor FixtureGate {
    private var opened = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func open() {
        guard !opened else { return }
        opened = true
        for waiter in waiters { waiter.resume() }
        waiters.removeAll()
    }

    func isOpen() -> Bool { opened }

    func wait() async {
        guard !opened else { return }
        await withCheckedContinuation { waiters.append($0) }
    }
}

struct FixtureHostConditions {
    var cpuPercent: MachineCPUShare = MachineCPUShare(percent: 0)
    var memoryPressure: MemoryPressureLevel = .normal
    var thermalState: ThermalLevel = .nominal
    var swapDeltaBytes: UInt64 = 0
    /// Defaults describe a quiet machine: nothing here triggers a rule, so a scenario
    /// that changes one field opens exactly the rule it names. A single gibibyte free
    /// would have opened the disk rule underneath every other scenario.
    var diskFreeBytes: UInt64 = 100 * 1_073_741_824
    var diskFreePercent: Double = 50
    var userProcessCount: Int?
    var memoryAvailableBytes: UInt64?
    /// An ordinary day's pool, far under every mark.
    var ptyPool: PtyPool? = PtyPool(used: 30, limit: 511)

    func sample(at date: Date) throws -> HostSample {
        try HostSample(
            capturedAt: date,
            cpuPercent: cpuPercent,
            memoryUsedBytes: 1,
            memoryTotalBytes: 2,
            memoryPressure: memoryPressure,
            swapDeltaBytes: swapDeltaBytes,
            thermalState: thermalState,
            diskFreeBytes: diskFreeBytes,
            diskFreePercent: diskFreePercent,
            userProcessCount: userProcessCount ?? 0,
            memoryAvailableBytes: memoryAvailableBytes
        )
    }
}

/// Wall time and monotonic time move together and only when a test says so. Rule
/// durations are measured on the monotonic clock and observation times on the wall
/// clock, so a duration-based rule cannot be reached without both.
final class FixtureClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date: Date
    private var uptime: TimeInterval = 1_000

    init(_ date: Date) {
        self.date = date
    }

    func now() -> Date { lock.withLock { date } }
    func monotonic() -> TimeInterval { lock.withLock { uptime } }

    func advance(by interval: TimeInterval) {
        lock.withLock {
            date = date.addingTimeInterval(interval)
            uptime += interval
        }
    }

    /// A machine asleep: the wall clock keeps going and uptime does not. This is
    /// the whole of what a sleep looks like from inside the helper, and the only
    /// way a case can produce one.
    func sleep(for interval: TimeInterval) {
        lock.withLock { date = date.addingTimeInterval(interval) }
    }
}

/// What the power domain would say, for a case that needs it to say something.
final class FixtureClamshellFacts: ClamshellFactsReading, @unchecked Sendable {
    private let lock = NSLock()
    private var clamshellSleep: Bool?
    private var wouldSleep: Bool?

    init(lastSleepWasClamshell: Bool? = nil, clamshellWouldSleep: Bool? = nil) {
        self.clamshellSleep = lastSleepWasClamshell
        self.wouldSleep = clamshellWouldSleep
    }

    func lastSleepWasClamshell() -> Bool? { lock.withLock { clamshellSleep } }
    func clamshellWouldSleep() -> Bool? { lock.withLock { wouldSleep } }

    func set(lastSleepWasClamshell value: Bool?) {
        lock.withLock { clamshellSleep = value }
    }

    func set(clamshellWouldSleep value: Bool?) {
        lock.withLock { wouldSleep = value }
    }
}

final class FixtureEventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []

    func append(_ event: String) { lock.withLock { storage.append(event) } }
    func values() -> [String] { lock.withLock { storage } }
    func reset() { lock.withLock { storage.removeAll() } }
    func remove(_ event: String) { lock.withLock { storage.removeAll { $0 == event } } }

    func waitForContaining(_ needle: String) async -> Bool {
        await wait { $0.contains(needle) }
    }

    func waitForPrefix(_ prefix: String) async -> Bool {
        await wait { $0.hasPrefix(prefix) }
    }

    private func wait(for predicate: @escaping (String) -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < deadline {
            if lock.withLock({ storage.contains(where: predicate) }) { return true }
            try? await Task.sleep(for: .milliseconds(1))
        }
        return lock.withLock { storage.contains(where: predicate) }
    }
}

/// What `ps` prints, in a case that says so.
///
/// Empty by default and deliberately: a fixture that called the real `ps` would judge
/// whatever the machine running the tests happens to be doing, and the end-to-end
/// cases assert exactly which rules a scenario opens.
final class FixtureSystemProcessListing: SystemProcessListing, @unchecked Sendable {
    private let lock = NSLock()
    private var output: String
    private var failure: (any Error)?
    private var delay: TimeInterval = 0

    init(output: String = "", failure: (any Error)? = nil) {
        self.output = output
        self.failure = failure
    }

    func prints(_ next: String) {
        lock.withLock { output = next }
    }

    /// For the case about a machine that will not answer: the panel has to say so
    /// rather than show half a picture as a whole one.
    func fails(with error: any Error = SystemProcessError.couldNotRun) {
        lock.withLock { failure = error }
    }

    /// For the case about a machine too slow to answer in time: on 2026-11-04
    /// `ps` overran its five seconds twice on a starved processor.
    func takes(_ seconds: TimeInterval) {
        lock.withLock { delay = seconds }
    }

    func list() throws -> String {
        let delay = lock.withLock { self.delay }
        if delay > 0 { Thread.sleep(forTimeInterval: delay) }
        return try lock.withLock {
            if let failure { throw failure }
            return output
        }
    }
}

final class FixtureProcessProvider: ProcessProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var remaining: [[ProcessSnapshot]]
    private var last: [ProcessSnapshot]

    /// The base the shares in these snapshots are against. Eight rather than whatever
    /// the build machine has, so a case can say "one busy core" and mean it.
    let processorCount: Int

    private var failure: Error?
    private var retired: Set<ProcessIdentity> = []

    init(_ values: [[ProcessSnapshot]], processorCount: Int = 8) {
        remaining = values
        last = values.last ?? []
        self.processorCount = processorCount
    }

    private var machine: (any ProcessProviding)?

    /// Every later scan finds this machine's own processes: for a case whose
    /// commands are real.
    func goLive() {
        lock.withLock { machine = LibprocProcessProvider() }
    }

    /// Every later scan finds [processes], whatever lists were left: for a
    /// case about a process that starts between two cycles.
    func list(_ processes: [ProcessSnapshot]) {
        lock.withLock {
            remaining = []
            last = processes
        }
    }

    /// Makes every later scan fail the way a real one can.
    func fail(with error: Error) {
        lock.withLock { failure = error }
    }

    private var gate: (entered: DispatchSemaphore, open: DispatchSemaphore)?

    /// Holds the next scan until the case opens it: [entered] is signalled as
    /// the scan begins to wait, and the scan goes on when [open] is. For a case
    /// about what happens while the helper awaits a scan.
    func holdNextScan() -> (entered: DispatchSemaphore, open: DispatchSemaphore) {
        let held = (entered: DispatchSemaphore(value: 0), open: DispatchSemaphore(value: 0))
        lock.withLock { gate = held }
        return held
    }

    /// The group a PID belongs to: its parent when it has a real one, itself
    /// otherwise. That is what a session tree looks like from `getpgid`.
    func processGroup(of pid: pid_t) -> pid_t {
        lock.withLock {
            let known = remaining.flatMap { $0 } + last
            guard let process = known.first(where: { $0.identity.pid == pid }) else { return pid }
            return process.parentPID > 1 ? process.parentPID : pid
        }
    }

    /// Drops a process from every later scan, which is what a signalled process
    /// does. Without it a stop waits out its whole escalation on processes that
    /// cannot exit because nothing here ever kills them.
    ///
    /// A group signal takes the group: signalling only the number it was given
    /// would leave the children of a stopped root behind, and the stop would
    /// report a tree it had actually taken as half remaining.
    func retire(pid: pid_t) {
        lock.withLock {
            let known = remaining.flatMap { $0 } + last
            let gone = known.filter { process in
                let group = process.parentPID > 1 ? process.parentPID : process.identity.pid
                return process.identity.pid == pid || group == pid
            }.map(\.identity)
            retired.formUnion(gone)
        }
    }

    /// The last list repeats: a fixture whose processes never change needs one entry,
    /// and a fixture that runs more cycles than it listed does not silently empty out.
    func snapshot() throws -> [ProcessSnapshot] {
        if let held = lock.withLock({ defer { gate = nil }; return gate }) {
            held.entered.signal()
            held.open.wait()
        }
        if let failure = lock.withLock({ failure }) { throw failure }
        if let machine = lock.withLock({ machine }) { return try machine.snapshot() }
        return lock.withLock {
            if !remaining.isEmpty { last = remaining.removeFirst() }
            return last.filter { !retired.contains($0.identity) }
        }
    }
}

/// The lid, as a case says it is.
/// What the machine says is left in its battery, said by the case instead.
final class FixtureBattery: @unchecked Sendable {
    private let lock = NSLock()
    private var reading: BatteryReading?
    private var cannotRead = false

    /// A battery listed whose charge would not open (Linux, task 113).
    var unreadable: Bool {
        get { lock.withLock { cannotRead } }
        set { lock.withLock { cannotRead = newValue } }
    }

    /// - Parameter reading: `nil` is a Mac with no battery, or one whose source
    ///   would not answer.
    init(percent: Double = 100, isCharging: Bool = true) {
        reading = BatteryReading(
            percent: percent, isCharging: isCharging, isOnWallPower: isCharging
        )
    }

    init(reading: BatteryReading?) {
        self.reading = reading
    }

    func set(_ reading: BatteryReading?) {
        lock.withLock { self.reading = reading }
    }

    func read() -> BatteryReading? {
        lock.withLock { reading }
    }
}

/// The facts of the owner's presence, in a case's own hand.
final class FixturePresence: PresenceFactsReading, @unchecked Sendable {
    private let lock = NSLock()
    private var facts = PresenceFacts(
        locked: nil, onConsole: nil, lidClosed: nil, externalDisplay: nil, idleSeconds: nil, threshold: nil)

    func set(_ facts: PresenceFacts) { lock.withLock { self.facts = facts } }

    func read(onWallPower: Bool?) -> PresenceFacts { lock.withLock { facts } }
}

/// What the machine says about resolving names, in a case's own hand.
final class FixtureNameService: NameServiceReading, @unchecked Sendable {
    private let lock = NSLock()
    private var present: Bool?
    private var reads = 0

    /// - Parameter present: `nil` is a store that would not answer.
    init(present: Bool? = true) {
        self.present = present
    }

    func set(present: Bool?) {
        lock.withLock { self.present = present }
    }

    func hasNameService() -> Bool? {
        lock.withLock {
            reads += 1
            return present
        }
    }

    var readCount: Int { lock.withLock { reads } }
}

/// The descriptors of made-up processes, and how often anyone asked.
final class FixtureOpenFiles: @unchecked Sendable {
    private let lock = NSLock()
    private var byPID: [Int32: [String]] = [:]
    private var asked = 0

    func set(_ byPID: [Int32: [String]]) {
        lock.withLock { self.byPID = byPID }
    }

    func paths(of pid: Int32) -> [String] {
        lock.withLock {
            asked += 1
            return byPID[pid] ?? []
        }
    }

    var askedCount: Int { lock.withLock { asked } }
}

final class FixtureClamshell: ClamshellStateReading, @unchecked Sendable {
    private let lock = NSLock()
    private var closed: Bool?

    /// - Parameter closed: `nil` is a kernel that would not answer.
    init(closed: Bool? = false) {
        self.closed = closed
    }

    func set(closed: Bool?) {
        lock.withLock { self.closed = closed }
    }

    func isClosed() -> Bool? {
        lock.withLock { closed }
    }
}

/// Every intent the daemon asked for, in order.
final class RecordingSleepController: SleepControlling, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [SleepIntent] = []
    private var stood: Bool?

    /// What the controller says of the hold at the last sleep, as logind
    /// would on Linux (task 113); `nil`, the Mac's, by default.
    var holdStoodAtLastSleep: Bool? {
        get { lock.withLock { stood } }
        set { lock.withLock { stood = newValue } }
    }

    func holdStoodAtSleep(since moment: Date) -> Bool? { holdStoodAtLastSleep }

    /// What the holder says of its last release (Linux, task 113).
    var releaseSleeps: Bool? {
        get { lock.withLock { sleeps } }
        set { lock.withLock { sleeps = newValue } }
    }
    private var sleeps: Bool?

    /// The holder's word on a hold firm by itself, and on whether a shut
    /// lid nobody holds sleeps (Linux, task 113).
    var lidHoldFirmAlone: Bool {
        get { lock.withLock { firmAlone } }
        set { lock.withLock { firmAlone = newValue } }
    }
    private var firmAlone = false
    var closedLidSleeps: Bool? {
        get { lock.withLock { shutSleeps } }
        set { lock.withLock { shutSleeps = newValue } }
    }
    private var shutSleeps: Bool?

    var intents: [SleepIntent] { lock.withLock { stored } }

    func apply(intent: SleepIntent) throws -> SleepState {
        lock.withLock { stored.append(intent) }
        return SleepState(
            isPreventingSystemSleep: intent.holdIdle,
            isHoldingLid: intent.holdLid,
            lidRefusal: intent.lidRefusal,
            releasePending: false,
            lastError: nil,
            lidReleaseSleeps: releaseSleeps
        )
    }
}

final class FixtureSleepController: SleepControlling, @unchecked Sendable {
    private let events: FixtureEventLog?

    init(events: FixtureEventLog? = nil) {
        self.events = events
    }

    func apply(intent: SleepIntent) throws -> SleepState {
        if !intent.holdIdle, !intent.releaseMayWait { events?.append("sleep:off") }
        return SleepState(
            isPreventingSystemSleep: intent.holdIdle,
            isHoldingLid: intent.holdLid,
            lidRefusal: intent.lidRefusal,
            releasePending: false,
            lastError: nil
        )
    }
}

actor FixtureNoopIPCServer: LiveIPCServing {
    func start() async throws {}
    func stop() async throws {}
}

struct FixturePathResolver: ExecutablePathResolving {
    func resolveExecutablePath(_ path: String) -> String? { path }
}

/// Whether a signature asked for is validated yet, as
/// `CachingExecutableSignatureProvider` answers before its hash is done.
final class FixtureSignatures: @unchecked Sendable {
    private let lock = NSLock()
    private var validated = true

    var areValidated: Bool {
        get { lock.withLock { validated } }
        set { lock.withLock { validated = newValue } }
    }
}

struct FixtureSignatureProvider: ExecutableSignatureProviding {
    var signatures = FixtureSignatures()

    /// Codex, unless a case names Claude Code by where it lives: the jobs of
    /// background conversations are Claude Code's alone.
    func signature(forExecutableAt path: String) throws -> ExecutableSignature? {
        guard signatures.areValidated else { throw ExecutableSignatureError.notValidatedYet }
        if path.contains("/claude/versions/") {
            return ExecutableSignature(identifier: "com.anthropic.claude-code", teamIdentifier: "Q6L2SF6YDW")
        }
        return ExecutableSignature(identifier: "codex", teamIdentifier: "2DC432GLL2")
    }
}

/// Records what the daemon asked of the vendor configurations and remembers the
/// answer, so a case can both assert the order of the calls and start from a machine
/// that already has hooks installed.
final class FixtureHookEditor: HookConfigurationEditing, @unchecked Sendable {
    private let lock = NSLock()
    private let events: FixtureEventLog
    private var vendors: Set<AgentVendor>
    private var codexServer: MCPServerState = .unsupported

    init(events: FixtureEventLog, installed: Set<AgentVendor> = []) {
        self.events = events
        vendors = installed
    }

    func seed(installed: Set<AgentVendor>) { lock.withLock { vendors = installed } }

    /// What Codex's configuration says of the `saqlume` server; a double
    /// told nothing models no file and says `.unsupported`.
    func seed(codexServer state: MCPServerState) { lock.withLock { codexServer = state } }

    /// Moves with what is installed, as the real files would.
    func configurationStamp() -> String {
        lock.withLock {
            "fixture:" + vendors.map(\.rawValue).sorted().joined(separator: ",") + ":" + codexServer.rawValue
        }
    }

    func serverState(vendor: AgentVendor, serverURL _: URL) -> MCPServerState {
        vendor == .codex ? lock.withLock { codexServer } : .unsupported
    }

    func installedVendors(bridgeURL: URL) throws -> Set<AgentVendor> {
        lock.withLock { vendors }
    }

    func install(vendor: AgentVendor, bridgeURL: URL, statusLine _: StatusLineOnInstall) throws {
        lock.withLock { _ = vendors.insert(vendor) }
        events.append("hook:install:\(vendor.rawValue):\(bridgeURL.path)")
    }

    /// Enough of a reading for a route test: what this double was told to hold,
    /// and nothing invented about files it does not have.
    func inspect(vendor: AgentVendor, bridgeURL _: URL) -> HookConfigurationReading {
        let installed = lock.withLock { vendors.contains(vendor) }
        return HookConfigurationReading(
            state: installed ? .ready : .absent,
            configPath: "/fixture/\(vendor.rawValue).json"
        )
    }

    func remove(vendor: AgentVendor, bridgeURL: URL, statusLine _: StatusLineOnRemove) throws {
        lock.withLock { vendors.remove(vendor) }
        events.append("hook:remove:\(vendor.rawValue)")
    }

    func installed() -> Set<AgentVendor> { lock.withLock { vendors } }
}

final class FixtureCredentialStore: TelegramCredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private let events: FixtureEventLog
    private var storedToken: String?
    private var storedBinding: TelegramBinding?
    private var refusal: KeychainStoreError?

    init(events: FixtureEventLog) { self.events = events }

    func seed(token: String) throws { lock.withLock { storedToken = token } }
    /// Every read refuses so from now on, as a locked or missing store does;
    /// `nil` opens it again.
    func refuse(_ error: KeychainStoreError?) { lock.withLock { refusal = error } }
    func setToken(_ token: String) throws {
        lock.withLock { storedToken = token }
        events.append("credential:set:\(token)")
    }
    func token() throws -> String? {
        try lock.withLock {
            if let refusal { throw refusal }
            return storedToken
        }
    }
    func checkWritable() throws {
        try lock.withLock { if let refusal { throw refusal } }
    }
    func removeToken() throws {
        try lock.withLock {
            if let refusal { throw refusal }
            storedToken = nil
        }
        events.append("credential:remove-token")
    }
    func setBinding(_ binding: TelegramBinding) async throws {
        lock.withLock { storedBinding = binding }
    }
    func binding() async throws -> TelegramBinding? { lock.withLock { storedBinding } }
    func removeBinding() async throws {
        try lock.withLock {
            if let refusal { throw refusal }
            storedBinding = nil
        }
        events.append("credential:remove-binding")
    }
}

final class FixtureTelegramFactory: @unchecked Sendable {
    private let lock = NSLock()
    private let events: FixtureEventLog
    private var failures: Set<String> = []
    private var acceptFailures: Set<String> = []
    private var sessions: [FixtureTelegramSession] = []
    private var startWork: [String: @Sendable () async -> Void] = [:]

    init(events: FixtureEventLog) { self.events = events }

    /// Runs [work] inside the start of the next session made for [token],
    /// while the daemon waits for that start: how a case gets a stop in
    /// between (task 438).
    func duringStart(token: String, _ work: @escaping @Sendable () async -> Void) {
        lock.withLock { startWork[token] = work }
    }

    func failStart(token: String) { _ = lock.withLock { failures.insert(token) } }
    func failAccept(token: String) { _ = lock.withLock { acceptFailures.insert(token) } }

    /// Makes the final flush of a session already running refuse. Giving up
    /// ownership runs that flush, and what happens when it fails is not the same
    /// as what happens when a session refuses to start.
    func failFlush(token: String) {
        let live = lock.withLock { sessions.filter { $0.token == token } }
        for session in live { session.failFlush() }
    }

    /// Runs [work] inside the final flush of a session already running, while
    /// the daemon waits for it. The daemon is an actor and the flush an await:
    /// another request can be served in between, and this is how a case gets
    /// one there.
    func duringFlush(token: String, _ work: @escaping @Sendable () async -> Void) {
        let live = lock.withLock { sessions.filter { $0.token == token } }
        for session in live { session.duringFlush(work) }
    }

    /// Ends an outage. The sessions already made keep serving the daemon, so
    /// recovery has to reach them rather than only the next one built.
    func recoverAccept(token: String) {
        let live = lock.withLock { () -> [FixtureTelegramSession] in
            acceptFailures.remove(token)
            return sessions.filter { $0.token == token }
        }
        for session in live { session.recoverAccept() }
    }

    func make(token: String) throws -> any LiveTelegramRuntimeSession {
        events.append("factory:\(token)")
        let session = FixtureTelegramSession(
            token: token,
            events: events,
            shouldFail: lock.withLock { failures.contains(token) },
            shouldFailAccept: lock.withLock { acceptFailures.contains(token) },
            duringStart: lock.withLock { startWork.removeValue(forKey: token) }
        )
        lock.withLock { sessions.append(session) }
        return session
    }

    func activeTokens() -> [String] {
        lock.withLock { sessions }.filter { $0.isActive() }.map(\.token).sorted()
    }
}

final class FixtureTelegramSession: LiveTelegramRuntimeSession, @unchecked Sendable {
    let token: String
    private let lock = NSLock()
    private let events: FixtureEventLog
    private let shouldFail: Bool
    private var failingAccept: Bool
    private var failingFlush = false
    private var flushWork: (@Sendable () async -> Void)?
    private var active = false
    private let duringStart: (@Sendable () async -> Void)?

    init(
        token: String,
        events: FixtureEventLog,
        shouldFail: Bool,
        shouldFailAccept: Bool = false,
        duringStart: (@Sendable () async -> Void)? = nil
    ) {
        self.token = token
        self.events = events
        self.shouldFail = shouldFail
        failingAccept = shouldFailAccept
        self.duringStart = duringStart
    }

    func recoverAccept() { lock.withLock { failingAccept = false } }
    func failFlush() { lock.withLock { failingFlush = true } }
    func duringFlush(_ work: @escaping @Sendable () async -> Void) {
        lock.withLock { flushWork = work }
    }

    func start() async throws {
        await duringStart?()
        if shouldFail {
            events.append("session:\(token):start-failed")
            throw TelegramAPIError.httpFailure
        }
        lock.withLock { active = true }
        events.append("session:\(token):start")
    }
    func stopAccepting() async { events.append("session:\(token):stop-input") }
    func flushAccepted() async throws {
        if let work = lock.withLock({ () -> (@Sendable () async -> Void)? in
            defer { flushWork = nil }
            return flushWork
        }) {
            await work()
        }
        if lock.withLock({ failingFlush }) {
            events.append("session:\(token):flush-failed")
            throw TelegramAPIError.httpFailure
        }
        events.append("session:\(token):flush")
    }
    func accept(transition: RuleTransition, language: AppLanguage.Resolved) async throws {
        if lock.withLock({ failingAccept }) {
            events.append("session:\(token):accept-failed:\(transition.kind.rawValue)")
            throw LiveHelperDaemonError.telegramTransitionFailed
        }
        // The language is recorded because the resolution happens far from here —
        // the setting, the machine's preference and the fan-out are three
        // different places, and this is the only end of the path a case can see.
        events.append(
            "session:\(token):accept:\(transition.kind.rawValue):"
                + "\(language.rawValue):\(transition.stableID)"
        )
    }
    func accept(limitCall: LimitCall, language: AppLanguage.Resolved) async throws {
        if lock.withLock({ failingAccept }) {
            events.append("session:\(token):limit-failed:\(limitCall.kind.rawValue)")
            throw LiveHelperDaemonError.telegramTransitionFailed
        }
        events.append("session:\(token):limit:\(limitCall.kind.rawValue):\(language.rawValue):\(limitCall.id)")
    }
    func shutdown() async {
        lock.withLock { active = false }
        events.append("session:\(token):shutdown")
    }
    func isActive() -> Bool { lock.withLock { active } }
}

/// Stands in for launching the published hook executable. It records what it was
/// handed, which is how a case proves the daemon prewarmed the final file rather
/// than the source it copied from.
final class FixturePrewarm: @unchecked Sendable {
    private let lock = NSLock()
    private let events: FixtureEventLog
    private var rejected: Set<String> = []

    init(events: FixtureEventLog) { self.events = events }

    func reject(contents: String) { _ = lock.withLock { rejected.insert(contents) } }

    func call(_ url: URL) throws -> Int32 {
        let contents = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        events.append("hook:prewarm:\(url.path):\(contents)")
        return lock.withLock { rejected.contains(contents) ? 1 : 0 }
    }
}

/// Records what a confirmed stop signalled and tells the coordinator it landed.
///
/// The fixture reports processes that do not belong to it, and some of those PIDs
/// are held by something real on the machine running the tests. Without this the
/// end-to-end stop case would signal them.
final class FixtureStopSignalSender: StopSignalSending, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [StopSignalAttempt] = []
    private let retire: @Sendable (pid_t) -> Void

    init(retire: @escaping @Sendable (pid_t) -> Void = { _ in }) {
        self.retire = retire
    }

    /// Called at each signal, before it is recorded: a case about what the
    /// world looked like at the moment of the first signal looks there.
    func whenSent(_ body: @escaping @Sendable (StopSignalAttempt) -> Void) {
        lock.withLock { onSend = body }
    }

    private var onSend: (@Sendable (StopSignalAttempt) -> Void)?

    func send(_ signal: StopSignal, to target: StopSignalTarget) -> StopSignalOutcome {
        let attempt = StopSignalAttempt(signal: signal, target: target, outcome: .sent)
        lock.withLock { onSend }?(attempt)
        lock.withLock {
            recorded.append(attempt)
        }
        switch target {
        case let .process(identity): retire(identity.pid)
        case let .processGroup(groupID): retire(groupID)
        }
        return .sent
    }

    func attempts() -> [StopSignalAttempt] { lock.withLock { recorded } }

    /// Every PID this stop reached, in the order it reached them.
    func signalledPIDs() -> [pid_t] {
        attempts().compactMap { attempt in
            switch attempt.target {
            case let .process(identity): identity.pid
            case let .processGroup(groupID): groupID
            }
        }
    }
}

/// A stop escalates against the clock the daemon was given, so waiting is moving
/// that clock rather than spending the time. Returning immediately without moving
/// it turns every timed wait into a hot spin against a deadline that never comes.
struct FixtureStopSleeper: StopSleeping, Sendable {
    let clock: FixtureClock

    func sleep(for interval: TimeInterval) async throws {
        clock.advance(by: interval)
        await Task.yield()
    }
}

/// What the machine says its owner reads, said by the case rather than by the
/// machine the case runs on.
struct FixturePreferredLanguages: PreferredLanguageProviding {
    let preferredLanguages: [String]

    init(_ preferredLanguages: [String]) {
        self.preferredLanguages = preferredLanguages
    }
}

/// What the agent says about itself in its own session file, fixed for a case.
/// The jobs directory a case says, changed between cycles the way the
/// supervisor changes the real one.
final class FixtureClaudeJobReader: ClaudeJobReading, @unchecked Sendable {
    private let lock = NSLock()
    private var jobs: [ClaudeJob] = []
    private var forgotten: [String: String] = [:]
    private var transcripts: [String: [ConversationEntry]] = [:]
    private var files: [String: URL] = [:]

    private var gate: (entered: DispatchSemaphore, open: DispatchSemaphore)?

    func set(_ jobs: [ClaudeJob]) { lock.withLock { self.jobs = jobs } }
    /// The names the jobs' transcripts hold, by job.
    func set(forgotten: [String: String]) { lock.withLock { self.forgotten = forgotten } }
    /// The conversations the jobs' transcripts hold, by job.
    func set(transcripts: [String: [ConversationEntry]]) { lock.withLock { self.transcripts = transcripts } }

    /// Where the jobs' transcripts are, by job.
    func set(files: [String: URL]) { lock.withLock { self.files = files } }
    func transcript(of job: ClaudeJob) -> URL? { lock.withLock { files[job.id] } }

    /// Holds the next listing of the jobs until the case opens it, as
    /// `FixtureProcessProvider.holdNextScan()` holds a scan.
    func holdNextListing() -> (entered: DispatchSemaphore, open: DispatchSemaphore) {
        let held = (entered: DispatchSemaphore(value: 0), open: DispatchSemaphore(value: 0))
        lock.withLock { gate = held }
        return held
    }

    func jobIDs() -> [String] {
        if let held = lock.withLock({ defer { gate = nil }; return gate }) {
            held.entered.signal()
            held.open.wait()
        }
        return lock.withLock { jobs.map(\.id) }
    }
    func job(id: String) -> ClaudeJob? { lock.withLock { jobs.first { $0.id == id } } }
    func forgottenName(of job: ClaudeJob) -> String? {
        job.name == nil ? lock.withLock { forgotten[job.id] } : nil
    }
    func conversationSource(of job: ClaudeJob) -> ConversationSource? {
        guard let entries = lock.withLock({ transcripts[job.id] }) else { return nil }
        return ConversationSource(stamp: .init(modified: entries.count, size: off_t(entries.count)), read: { entries })
    }
}

/// The commands the owner ran with `!` that a session's file says since it
/// was last asked about: each is said once, at the first question about its
/// session, as the shipped reader says them.
final class FixtureConversationWrites: ConversationWritesReading, @unchecked Sendable {
    private let lock = NSLock()
    private var written: [String: Date] = [:]

    /// The conversation [id] of Claude Code was last written [at].
    func wrote(_ id: String, at: Date) {
        lock.withLock { written[id] = at }
    }

    func lastWritten(ofClaude conversations: [String]) -> [String: Date] {
        lock.withLock { written.filter { conversations.contains($0.key) } }
    }
}

final class FixtureOwnerCommands: OwnerShellCommandReading, @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [String: [ConversationSaid]] = [:]
    /// The turns the cases' readings stood at, in their order.
    private(set) var turns: [TurnMoment] = []
    /// Whether a hook asked for each of them, not a cycle.
    private(set) var atEvents: [Bool] = []

    /// The owner ran [command] at [at] in the session [sessionID] of [vendor].
    func ran(_ command: String, at: Date, vendor: AgentVendor, sessionID: String) {
        wrote(.command, command, at: at, vendor: vendor, sessionID: sessionID)
    }

    /// The conversation's file of the session [sessionID] of [vendor] says
    /// [text] of [kind] written at [at].
    func wrote(
        _ kind: ConversationSaid.Kind, _ text: String, at: Date, vendor: AgentVendor, sessionID: String,
        asks: Bool = false, ask: CodexAsk? = nil
    ) {
        lock.withLock {
            waiting["\(vendor.rawValue):\(sessionID)", default: []]
                .append(.init(kind: kind, text: text, at: at, asks: asks, ask: ask))
        }
    }

    /// The conversation's file of the session says [said].
    func wrote(_ said: ConversationSaid, vendor: AgentVendor, sessionID: String) {
        lock.withLock { waiting["\(vendor.rawValue):\(sessionID)", default: []].append(said) }
    }

    func newSaid(
        vendor: AgentVendor, sessionID: String, after floor: Date?, turn: TurnMoment, atEvent: Bool
    ) -> [ConversationSaid] {
        lock.withLock {
            turns.append(turn)
            atEvents.append(atEvent)
            let said = waiting.removeValue(forKey: "\(vendor.rawValue):\(sessionID)") ?? []
            // Pictures pass the floor, said early, as the reader has them.
            return said.compactMap { said in
                guard let floor, said.at <= floor else { return said }
                guard said.kind == .pictures else { return nil }
                var early = said
                early.early = true
                return early
            }
        }
    }
}

/// The errors the files of codex threads say their turns ended on, set by a
/// case between cycles, each said once.
final class FixtureCodexTurnFailures: CodexTurnFailureReading, @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [String: [CodexTurnFailure]] = [:]
    /// Whether a hook asked for each reading, not a cycle.
    private(set) var atEvents: [Bool] = []

    /// A turn of [threadID] ended on [text] at [at].
    func failed(_ text: String, at: Date, threadID: String, info: CodexErrorInfo? = nil) {
        lock.withLock {
            waiting[threadID.lowercased(), default: []].append(.init(text: text, at: at, info: info))
        }
    }

    func newFailures(threadID: String, after floor: Date?, atEvent: Bool) -> [CodexTurnFailure] {
        lock.withLock {
            atEvents.append(atEvent)
            let said = waiting.removeValue(forKey: threadID.lowercased()) ?? []
            return said.filter { failure in floor.map { failure.at > $0 } ?? true }
        }
    }
}

/// Whether the agents' servers answer, as a case says.
final class FixtureResumeServers: ResumeServerAsking, @unchecked Sendable {
    private let lock = NSLock()
    private var answering: Set<String> = []
    private var log: [String] = []

    /// Every agent whose server was asked, in order.
    var asked: [String] { lock.withLock { log } }

    func answer(for agent: String) { lock.withLock { _ = answering.insert(agent) } }

    func answers(_ agent: String) async -> Bool {
        lock.withLock {
            log.append(agent)
            return answering.contains(agent)
        }
    }
}

/// The ends of the owner's `/compact` the files of Claude Code's
/// conversations say, set by a case between cycles, each said once.
final class FixtureCompactionEnds: CompactionEndReading, @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [String: [CompactionEnd]] = [:]

    /// A `/compact` of [sessionID] wrote its result at [at].
    func ended(at: Date, sessionID: String) {
        lock.withLock { waiting[sessionID, default: []].append(.init(at: at)) }
    }

    func newEnds(sessionID: String) -> [CompactionEnd] {
        lock.withLock { waiting.removeValue(forKey: sessionID) ?? [] }
    }
}

/// The counts the files of codex threads say, set by a case between cycles,
/// and the threads each reading asked about.
final class FixtureCodexTokenCounts: CodexTokenCountReading, @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [String: CodexTokenCount] = [:]
    private var asked: [[String]] = []

    /// The file of [thread] says [count] from now on.
    func say(_ count: CodexTokenCount, thread: String) {
        lock.withLock { counts[thread.lowercased()] = count }
    }

    /// The threads of each reading so far.
    var readings: [[String]] { lock.withLock { asked } }

    func tokenCounts(of threads: [String]) -> [String: CodexTokenCount] {
        lock.withLock {
            asked.append(threads)
            var found: [String: CodexTokenCount] = [:]
            for thread in threads {
                if let count = counts[thread.lowercased()] { found[thread] = count }
            }
            return found
        }
    }
}

/// codex's table of threads and its index of names, changed between cycles
/// the way codex changes the real ones. `nil` facts is a table that cannot be
/// read.
final class FixtureCodexThreads: CodexThreadFactsReading, @unchecked Sendable {
    private let lock = NSLock()
    private var table: [String: CodexThreadTable.Facts]? = [:]
    private var names: [String: String] = [:]
    private var records: [String: CodexThreadTable.Record]? = [:]

    private var gate: (entered: DispatchSemaphore, open: DispatchSemaphore)?

    func set(_ table: [String: CodexThreadTable.Facts]?) { lock.withLock { self.table = table } }
    func set(names: [String: String]) { lock.withLock { self.names = names } }
    func set(records: [String: CodexThreadTable.Record]?) { lock.withLock { self.records = records } }
    func records(of threads: [String]) -> [String: CodexThreadTable.Record]? {
        lock.withLock { records?.filter { threads.contains($0.key) } }
    }

    /// Holds the next read of the table until the case opens it, as
    /// `FixtureProcessProvider.holdNextScan()` holds a scan.
    func holdNextRead() -> (entered: DispatchSemaphore, open: DispatchSemaphore) {
        let held = (entered: DispatchSemaphore(value: 0), open: DispatchSemaphore(value: 0))
        lock.withLock { gate = held }
        return held
    }

    func facts(of threads: [String]) -> [String: CodexThreadTable.Facts]? {
        if let held = lock.withLock({ defer { gate = nil }; return gate }) {
            held.entered.signal()
            held.open.wait()
        }
        return lock.withLock { table?.filter { threads.contains($0.key) } }
    }
    func name(of thread: String) -> String? { lock.withLock { names[thread] } }
}

final class FixtureSessionFiles: AgentSessionMetadataReading, @unchecked Sendable {
    private let lock = NSLock()
    private var byPID: [Int32: AgentSessionMetadata] = [:]
    private var loaded: [LoadedAgentThread]?

    func set(_ metadata: AgentSessionMetadata, pid: Int32) { lock.withLock { byPID[pid] = metadata } }
    func metadata(for identity: ProcessIdentity, vendor: AgentVendor) -> AgentSessionMetadata? {
        lock.withLock { byPID[identity.pid] }
    }

    /// The threads Codex's shared server holds loaded; nothing, as from a
    /// server that could not be asked, until a case says.
    func set(loaded threads: [LoadedAgentThread]?) { lock.withLock { loaded = threads } }
    func threads(loadedBy servers: [ProcessIdentity], vendor: AgentVendor) -> [LoadedAgentThread]? {
        vendor == .codex ? lock.withLock { loaded } : nil
    }
}

struct FixtureSessionMetadataReader: AgentSessionMetadataReading {
    let metadata: AgentSessionMetadata?
    var byPID: [Int32: AgentSessionMetadata] = [:]
    var now: FixtureSessionFiles?

    func metadata(
        for identity: ProcessIdentity,
        vendor: AgentVendor
    ) -> AgentSessionMetadata? {
        now?.metadata(for: identity, vendor: vendor) ?? byPID[identity.pid] ?? metadata
    }

    func threads(loadedBy servers: [ProcessIdentity], vendor: AgentVendor) -> [LoadedAgentThread]? {
        now?.threads(loadedBy: servers, vendor: vendor)
    }
}

/// One call the helper made to the window.
struct FixtureWindowCall: Equatable, Sendable {
    let name: String
    let arguments: [String: JSONValue]
}

/// The window, as far as the helper's calls to it go.
///
/// Not a double of the broker: it subscribes to the daemon's own router the
/// way the window does, takes every `app_call`, notes it, and answers through
/// the daemon's `app_call_done` route with what the case said. So a case about
/// an agent route drives the broker the helper ships with, and a route that
/// should not have reached the window and did is a call noted here.
actor FixtureWindow {
    private(set) var calls: [FixtureWindowCall] = []
    /// The `expires_at` of each call, in the order of `calls`: how long the
    /// helper waits for the answer.
    private(set) var expiries: [Double] = []
    private var listening: Task<Void, Never>?

    /// Subscribed before it returns, so a call made the moment after is taken.
    static func open(
        on daemon: LiveHelperDaemon,
        answering answer: [String: JSONValue],
        refusing: Bool = false
    ) async throws -> FixtureWindow {
        let started = await daemon.socket
        let socket = try XCTUnwrap(started, "the daemon has no socket stage")
        let events = await socket.router.appCallEvents()
        let window = FixtureWindow()
        await window.listen(to: events, daemon: daemon, answer: refusing ? nil : answer)
        return window
    }

    func close() {
        listening?.cancel()
    }

    private func listen(
        to events: AsyncStream<ServerEventEnvelope>,
        daemon: LiveHelperDaemon,
        answer: [String: JSONValue]?
    ) {
        listening = Task {
            for await event in events {
                guard case let .string(callID)? = event.payload["call_id"],
                      case let .string(name)? = event.payload["name"],
                      case let .object(arguments)? = event.payload["arguments"] else { continue }
                if case let .number(expiresAt)? = event.payload["expires_at"] {
                    expiries.append(expiresAt)
                }
                note(FixtureWindowCall(name: name, arguments: arguments))
                _ = try? await daemon.handle(.appCallDone(callID: callID, result: answer, error: answer == nil ? "request_failed" : nil))
            }
        }
    }

    private func note(_ call: FixtureWindowCall) {
        calls.append(call)
    }
}

/// The command lines of a case's processes, by pid.
struct FixtureCommandLines: CommandLineReading {
    let lines: [Int32: [String]]

    func commandLine(of identity: ProcessIdentity) -> [String] { lines[identity.pid] ?? [] }
}

/// No process's times can be read.
struct NoRunTimes: RunTimeReading {
    func times(of identity: ProcessIdentity) -> RunTimes? { nil }
}

/// The hand that pauses runs, over a case's made-up processes: what it
/// stopped reads as stopped, and what it was to do later waits for the case.
final class FixtureRunHands: @unchecked Sendable {
    struct Sent: Equatable {
        let process: ProcessIdentity
        let signal: Int32
    }

    private let lock = NSLock()
    private let provider: FixtureProcessProvider
    private var log: [Sent] = []
    private var stopped: Set<ProcessIdentity> = []
    private var refusing: Set<ProcessIdentity> = []
    private var pending: [@Sendable () -> Void] = []
    private var quiet: Set<ProcessIdentity> = []

    init(_ provider: FixtureProcessProvider) { self.provider = provider }

    var sent: [Sent] { lock.withLock { log } }
    var standing: Set<ProcessIdentity> { lock.withLock { stopped } }
    /// Those that run at a lower priority.
    var lowered: Set<ProcessIdentity> { lock.withLock { quiet } }

    func sent(_ signal: Int32) -> [ProcessIdentity] { sent.filter { $0.signal == signal }.map(\.process) }

    func refuse(_ process: ProcessIdentity) { lock.withLock { _ = refusing.insert(process) } }

    /// What was put off for the grace is done now.
    func passGrace() {
        let work = lock.withLock {
            defer { pending = [] }
            return pending
        }
        for work in work { work() }
    }

    var hands: RunHands {
        RunHands(
            table: { [self] in
                (try? provider.snapshot())?.map { process in
                    ProcessSnapshot(
                        identity: process.identity, parentPID: process.parentPID,
                        resolvedExecutablePath: process.resolvedExecutablePath, cwd: process.cwd,
                        cpuPercent: process.cpuPercent, residentBytes: process.residentBytes,
                        basename: process.basename, tty: process.tty,
                        stopped: standing.contains(process.identity), processGroupID: process.processGroupID)
                }
            },
            signal: { [self] process, signal in
                lock.withLock {
                    if refusing.contains(process), signal == SIGSTOP { return .refused }
                    log.append(Sent(process: process, signal: signal))
                    if signal == SIGSTOP { stopped.insert(process) }
                    if signal == SIGCONT { stopped.remove(process) }
                    return .sent
                }
            },
            later: { [self] _, work in lock.withLock { pending.append(work) } },
            lower: { [self] process, lowered in
                lock.withLock {
                    if lowered { quiet.insert(process) } else { quiet.remove(process) }
                }
            })
    }
}

/// No process has a socket.
struct NoLocalConnections: LocalConnectionReading {
    func connections(of identity: ProcessIdentity) -> LocalConnections { LocalConnections() }
}

/// No process has a file open.
struct NoOpenFileIDs: OpenFileIDReading {
    func fileIDs(of identity: ProcessIdentity) -> Set<LoadFileID> { [] }
}

extension LiveHelperDaemon {
    /// Takes the line of `key`, which the fixture booted with and set back
    /// behind the helper's back, out of the settings file, and the file with it
    /// when nothing else is there.
    func forgetBootLine(of key: String, in data: URL) async throws {
        let desk = try requireFoundation().settings
        settingLocks.owed?.insert(key)
        await payLines(desk: desk, files: HelperStateFile(data: data))
        let file = data.appendingPathComponent(SettingsFile.name)
        guard (try? Data(contentsOf: file)) == Data(SettingsFile.header.utf8) else { return }
        try FileManager.default.removeItem(at: file)
        await desk.look(now: true)
    }
}

extension Settings {
    /// What a helper would start with from the files in `data`: its state and
    /// the settings file over it, or `settings.json` when nothing was moved.
    static func kept(in data: URL) throws -> Settings {
        let files = HelperStateFile(data: data)
        guard let state = try files.read() else {
            return try XCTUnwrap(try files.readFormer(), "nothing is kept in \(data.path)")
        }
        return state.taking(SettingsReading.effective(data: data))
    }
}

/// GitHub for a case that never asks it.
struct UnaskedReleaseChecker: GitHubReleaseChecking {
    func check(feedURL: URL, currentVersion: String) async throws -> ReleaseStatus {
        XCTFail("asked \(feedURL) about a release")
        throw GitHubReleaseCheckerError.unreachable
    }
}
