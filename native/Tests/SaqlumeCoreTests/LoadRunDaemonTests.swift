#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import XCTest

@testable import SaqlumeCore

/// The watch of heavy runs past the queue in the helper (task 150, design §3
/// and §4): what the sampling cycle measures reaches the snapshot beside the
/// desk, stays there when the desk changes between cycles, and goes with
/// monitoring and with the desk.
final class LoadRunDaemonTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static let wrapperPath = "/Users/me/Library/Application Support/Saqlume/bin/saqlume-run"

    /// A Codex session of the direct mode, recognised by the fixture's
    /// signature provider.
    private static let agent = process(
        pid: 4_242, parent: 1, ago: 3_600,
        path: "/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/bin/codex",
        basename: "codex")
    /// A command of the session past the queue: a shell and the tool it runs.
    private static let shell = process(pid: 6_000, parent: 4_242, ago: 30, path: "/bin/zsh", basename: "zsh")
    private static let tool = process(pid: 6_001, parent: 6_000, ago: 29, path: "/usr/bin/java", basename: "java")
    /// `saqlume-run` with a place, its command and the command's step: a run
    /// nested in it is part of its tree.
    private static let wrapper = process(pid: 5_151, parent: 4_242, ago: 60, path: wrapperPath, basename: "saqlume-run")
    private static let command = process(pid: 5_252, parent: 5_151, ago: 50, path: "/bin/zsh", basename: "zsh")
    private static let step = process(pid: 5_353, parent: 5_252, ago: 40, path: "/usr/bin/swift", basename: "swift")
    private static let nested = process(pid: 5_454, parent: 5_252, ago: 30, path: wrapperPath, basename: "saqlume-run")
    private static let nestedStep = process(pid: 5_555, parent: 5_454, ago: 20, path: "/usr/bin/swift", basename: "swift")
    private static let table = [agent, shell, tool, wrapper, command, step, nested, nestedStep]

    /// The cores of this Mac: the threshold is a share of them, so the run
    /// burns all of them and is heavy on any Mac.
    private static let ncpu = Double(LiveHelperDaemon.loadMachine().ncpu)
    /// What the wrapper's tree burns, its step and its nested step: below the
    /// heaviness floor, so that it is light on any machine. Three cores were
    /// heavy where a place's share is under four cores (a Mac or a Linux box
    /// of fewer than eight), and a wrapper with no place became a second row.
    private static let wrapperTree = LoadRunWatch.heavyFloor * 0.8
    private static let conversation = "019b0000-0000-7000-8000-000000000150"

    private var nextConnection: UInt64 = 1_000
    private var times: BurningTimes?

    // MARK: - Cases

    /// Two minutes of the cycle: the run past the queue stands in the
    /// snapshot with its session and reason, and the holder's use is its
    /// whole tree, the nested run's step included. A grant between two
    /// cycles shows the desk anew and keeps both.
    func testTheCycleShowsARunPastTheQueueAndWhatTheHolderUses() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        let row = try await Self.makeTheSessionOwn(running.daemon)
        try await takePlace(running)

        try await cycles(26, fixture, running)

        let desk = try await shownDesk(running)
        XCTAssertEqual(desk.sessionRuns.count, 1)
        let run = try XCTUnwrap(desk.sessionRuns.first)
        XCTAssertEqual(run.key, "6000-\(Self.shell.identity.startTime)")
        XCTAssertEqual(run.session, row.id)
        XCTAssertEqual(run.why, .noWrapper)
        XCTAssertEqual(run.command, ["java", "-jar", "big.jar"])
        XCTAssertEqual(run.cores, Self.ncpu, accuracy: 0.01)
        XCTAssertEqual(desk.cpus, LiveHelperDaemon.loadMachine().ncpu)
        XCTAssertEqual(desk.holders.first?.cores ?? 0, Self.wrapperTree, accuracy: 0.01, "the step and the nested step")

        let state = await running.daemon.loadDeskWiring.desk?.state()
        await running.daemon.showLoadDesk(try XCTUnwrap(state))
        let shownAgain = try await shownDesk(running)
        XCTAssertEqual(shownAgain.sessionRuns, desk.sessionRuns, "a grant between cycles erased the rows")
        XCTAssertEqual(shownAgain.holders.first?.cores, desk.holders.first?.cores)
        await running.runtime.shutdown()
    }

    /// The same cycle counts each process once for the load block (task 606):
    /// the held run and the one past the queue are parts of the session's
    /// row, and the session's own is the agent. Monitoring off takes it away.
    func testTheCycleSumsWhatLoadsTheMachineBySession() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        let row = try await Self.makeTheSessionOwn(running.daemon)
        try await takePlace(running)

        try await cycles(26, fixture, running)

        let snapshot = await running.daemon.shared.snapshot()
        let load = try XCTUnwrap(snapshot?.machineLoad)
        let mine = load.groups.filter { $0.session == row.id }
        XCTAssertEqual(mine.map(\.kind), [.sessionRun, .run, .session])
        XCTAssertEqual(mine[0].key, "6000-\(Self.shell.identity.startTime)")
        // No more than the fixture's machine has, whatever this Mac burns.
        XCTAssertEqual(mine[0].cores, min(Self.ncpu, Double(load.cpus)), accuracy: 0.01)
        XCTAssertEqual(mine[0].processes?.map(\.pid), [6_000, 6_001])
        XCTAssertEqual(mine[1].cores, Self.wrapperTree, accuracy: MachineLoadComposer.coreStep)
        XCTAssertNotNil(mine[1].token)
        XCTAssertEqual(try XCTUnwrap(load.ownCores), Self.ncpu + Self.wrapperTree, accuracy: 0.1)

        _ = try await running.daemon.handle(.setSessionOwn(.session(row.id), own: false), context: .inProcess)
        try await cycles(1, fixture, running)
        let foreign = await running.daemon.shared.snapshot()?.machineLoad
        XCTAssertEqual(foreign?.groups.filter { $0.session == row.id }, [], "a foreign session is outside saqlume")
        await running.runtime.shutdown()
    }

    /// Every core taken by others (task 462): the run gets half a core and
    /// stands in line for the rest of the Mac. It is noticed as one that got
    /// them all, and its row says what it gets.
    func testTheCycleShowsARunABusyMacStarves() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        _ = try await Self.makeTheSessionOwn(running.daemon)
        times?.set(Self.tool.identity.pid, to: 0.5)
        // Its threads in line outnumber a small Mac's cores: waiting for the
        // three of CI's alone, with the half it gets, it would ask for
        // `wantedFloor` and no more, which is light on any machine.
        times?.starve(Self.tool.identity.pid, of: max(Self.ncpu, LoadRunWatch.wantedFloor * 2))

        try await cycles(26, fixture, running)

        let desk = try await shownDesk(running)
        XCTAssertEqual(desk.sessionRuns.map(\.key), ["6000-\(Self.shell.identity.startTime)"])
        XCTAssertEqual(desk.sessionRuns.first?.cores ?? 0, 0.5, accuracy: 0.01)
        await running.runtime.shutdown()
    }

    /// A run on pause holds no place: the snapshot shows it in a list of its
    /// own, and the cycle's measures laid over the desk leave it there.
    func testTheCycleLeavesAStandingRunOnTheDesk() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        _ = try await Self.makeTheSessionOwn(running.daemon)
        try await takePlace(running)
        try await cycles(26, fixture, running)
        let read = await running.daemon.loadDeskWiring.desk?.state()
        var state = try XCTUnwrap(read)
        let standing = LoadDeskStanding(
            token: "stood", session: nil, cwd: "/Users/me/p", label: "night", command: ["night.sh"],
            since: Self.now, stoodAt: Self.now, by: [.owner], position: nil, stopping: false,
            sessionName: nil, class: .idle, routine: nil, memoryMB: 512)
        state.standing = [standing]

        await running.daemon.showLoadDesk(state)

        let desk = try await shownDesk(running)
        XCTAssertEqual(desk.standing, [standing])
        XCTAssertEqual(desk.sessionRuns.count, 1, "the cycle's rows are not laid over the desk")
        XCTAssertEqual(desk.holders.first?.cores ?? 0, Self.wrapperTree, accuracy: 0.01)
        await running.runtime.shutdown()
    }

    /// Monitoring off: the rows and the measures leave the snapshot.
    func testMonitoringOffTakesTheRowsAway() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        _ = try await Self.makeTheSessionOwn(running.daemon)
        try await takePlace(running)
        try await cycles(26, fixture, running)
        let before = try await shownDesk(running)
        XCTAssertEqual(before.sessionRuns.count, 1)

        _ = try await running.daemon.handle(
            .updateSettings(Settings(sleepMode: .off, monitoringEnabled: false)), context: .inProcess)
        await running.daemon.runSamplingCycle()

        let after = try await shownDesk(running)
        XCTAssertEqual(after.sessionRuns, [])
        XCTAssertNil(after.cpus)
        XCTAssertNil(after.holders.first?.cores)
        await running.runtime.shutdown()
    }

    /// The desk stopped: nothing it measured is kept.
    func testStoppingTheDeskForgetsWhatWasMeasured() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        _ = try await Self.makeTheSessionOwn(running.daemon)
        try await cycles(26, fixture, running)
        let shown = await running.daemon.loadRunsShown
        XCTAssertEqual(shown?.rows.count, 1)

        await running.daemon.stopLoadDesk()

        let after = await running.daemon.loadRunsShown
        XCTAssertNil(after)
        await running.runtime.shutdown()
    }

    /// The session is left one note about its run, in the window's
    /// language, in the box its conversation's bridge reads, for its root;
    /// the row says so. A run that calmed down and was noticed again is
    /// not told twice.
    func testTheSessionIsToldOnceAboutItsRun() async throws {
        let (fixture, running) = try await start(language: .ru)
        defer { fixture.remove() }
        _ = try await Self.makeTheSessionOwn(running.daemon)
        let box = LeaseNoticeBox(socketURL: try await running.daemon.requireFoundation().paths.socketURL)

        // The watch first looked as the helper came up, 11 s before these
        // cycles: 21 of them make 116 s, 22 make two minutes.
        try await cycles(21, fixture, running)
        XCTAssertNil(box.read(vendor: .codex, sessionID: Self.conversation), "told before two minutes")
        try await cycles(1, fixture, running)
        let told = try XCTUnwrap(box.read(vendor: .codex, sessionID: Self.conversation))
        XCTAssertTrue(told.hasPrefix("Saqlume заметил (наблюдение helper, а не слово владельца)"), told)
        XCTAssertTrue(told.contains("`java -jar big.jar` ест около"), told)
        let processes = try FileManager.default.contentsOfDirectory(atPath: box.directory.path)
            .compactMap(LeaseNoticeBox.process(ofNotice:))
        XCTAssertEqual(processes, [Self.agent.identity], "the note is not for the session's root")
        let shown = try await shownDesk(running)
        XCTAssertEqual(shown.sessionRuns.first?.told, true)

        // Calm for four minutes: the row goes. Heavy again for two: it is
        // back, and no second note joins the first.
        times?.set(6_001, to: 0)
        try await cycles(48, fixture, running)
        let calm = try await shownDesk(running)
        XCTAssertEqual(calm.sessionRuns, [])
        times?.set(6_001, to: Self.ncpu)
        try await cycles(26, fixture, running)
        let again = try await shownDesk(running)
        XCTAssertEqual(again.sessionRuns.count, 1)
        XCTAssertEqual(box.read(vendor: .codex, sessionID: Self.conversation), told)
        await running.runtime.shutdown()
    }

    // MARK: - The memory of heavy runs (task 463)

    private static let heavy = HeavyRunFingerprint(
        run: String(repeating: "a", count: 32),
        words: HeavyRunFingerprint.words(
            of: HeavyRunParser.runs(in: "java -jar big.jar", cwd: nil, home: nil)[0]))

    private func call(_ run: HeavyRunFingerprint?, ago: TimeInterval, _ running: RunningDaemon) async throws {
        _ = try await running.daemon.handle(.hookEvent(HookEvent(
            vendor: .codex, event: "PreToolUse", sessionID: Self.conversation, cwdBasename: "project",
            timestamp: Self.now.addingTimeInterval(-ago), run: HeavyRunCall(run))), context: .inProcess)
    }

    private func remembered(_ running: RunningDaemon) async throws -> HeavyRunMemory {
        HeavyRunMemory.read(boxes: try await running.daemon.requireFoundation().paths.runURL)
    }

    /// A run noticed past the queue is remembered as the bridge named its
    /// call, though a later call and a composite one came between; the file
    /// is where the bridge reads it.
    func testARunNoticedPastTheQueueIsRemembered() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        _ = try await Self.makeTheSessionOwn(running.daemon)
        try await call(Self.heavy, ago: 30.2, running)
        try await call(nil, ago: 30.1, running)
        try await call(HeavyRunFingerprint(run: String(repeating: "c", count: 32), words: Self.heavy.words), ago: 5, running)

        try await cycles(21, fixture, running)
        let early = try await remembered(running)
        XCTAssertEqual(early.entries.count, 0)
        try await cycles(2, fixture, running)

        let memory = try await remembered(running)
        XCTAssertEqual(memory.entries.mapValues(\.verdict), [Self.heavy.run: .heavy])
        await running.runtime.shutdown()
    }

    /// A script with a run of the desk under it asks for places itself.
    func testARunThatQueuesItselfIsNotRemembered() async throws {
        let inner = Self.process(pid: 6_100, parent: 6_000, ago: 20, path: Self.wrapperPath, basename: "saqlume-run")
        let (fixture, running) = try await start(extra: [inner])
        defer { fixture.remove() }
        _ = try await Self.makeTheSessionOwn(running.daemon)
        try await call(Self.heavy, ago: 30.2, running)
        nextConnection += 1
        running.daemon.connectionOpened(nextConnection)
        _ = try await running.daemon.handle(
            .takeLoadPlace(LoadPlaceRequest(label: "in", command: ["x"], cwd: "/private/project")),
            context: RequestContext(callerIdentity: inner.identity, connection: nextConnection))

        try await cycles(26, fixture, running)

        let desk = try await shownDesk(running)
        XCTAssertEqual(desk.sessionRuns.count, 1, "it is shown as before")
        let memory = try await remembered(running)
        XCTAssertEqual(memory.entries.count, 0)
        await running.runtime.shutdown()
    }

    /// The wrapper's own command line names the run, whole, in the folder it
    /// asked from; the bridge makes the same of the same command.
    func testARunShortInTheQueueIsRememberedLight() async throws {
        let (fixture, running) = try await start(
            lines: [5_151: [Self.wrapperPath, "--label", "t", "--", "flutter", "test", "--no-pub"]])
        defer { fixture.remove() }
        _ = try await Self.makeTheSessionOwn(running.daemon)
        let folder = fixture.root.path
        nextConnection += 1
        running.daemon.connectionOpened(nextConnection)
        let context = RequestContext(callerIdentity: Self.wrapper.identity, connection: nextConnection)
        let granted = try await running.daemon.handle(.takeLoadPlace(LoadPlaceRequest(
            label: "t", command: ["flutter"], cwd: folder)), context: context)
        guard case let .string(token)? = granted.payload["token"] else { return XCTFail("\(granted.payload)") }
        _ = try await running.daemon.handle(.loadPlaceLocked(token: token), context: context)
        fixture.clock.advance(by: 60)
        await running.daemon.connectionClosed(nextConnection)

        // The wrapper is still in the fixture's table: its end is not seen.
        try await cycles(1, fixture, running)
        let alive = try await remembered(running)
        XCTAssertEqual(alive.entries.count, 0)
        fixture.processProvider.list(Self.table.filter { $0.identity != Self.wrapper.identity })
        try await cycles(1, fixture, running)

        let memory = try await remembered(running)
        let bridge = try XCTUnwrap(HeavyRunCall(command: "flutter test > log", cwd: folder, home: nil).fingerprint)
        XCTAssertEqual(memory.verdict(of: bridge), .light)
        await running.runtime.shutdown()
    }

    func testAWrappersCommandAfterAnotherStepIsNoRunToMeasure() async throws {
        let (fixture, running) = try await start(lines: [
            5_151: [Self.wrapperPath, "--", "sh", "-c", "flutter pub get && flutter test"],
            5_454: [Self.wrapperPath, "--", "sh", "-c", "cd . && flutter test"],
        ])
        defer { fixture.remove() }
        let folder = fixture.root.path
        XCTAssertNil(running.daemon.heavyRun(ofWrapper: Self.wrapper.identity, cwd: folder))
        XCTAssertNotNil(running.daemon.heavyRun(ofWrapper: Self.nested.identity, cwd: folder))
        XCTAssertNil(running.daemon.heavyRun(ofWrapper: Self.command.identity, cwd: folder))
        await running.runtime.shutdown()
    }

    /// The queue is there for a session the owner made Saqlume's, watched:
    /// for any other the bridge lets the command go.
    func testTheGuardIsToldWhoseRunsQueue() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        func verdict(_ check: HeavyRunCheck) async throws -> JSONValue? {
            try await running.daemon.handle(.checkHeavyRun(check), context: .unknown).payload["verdict"]
        }
        let mine = HeavyRunCheck(vendor: .codex, sessionID: Self.conversation)
        let foreign = try await verdict(mine)
        XCTAssertEqual(foreign, .string("allow"))
        _ = try await Self.makeTheSessionOwn(running.daemon)
        let own = try await verdict(mine)
        XCTAssertEqual(own, .string("deny"))
        let byProcess = try await verdict(HeavyRunCheck(vendor: .codex, sessionID: "x", process: Self.agent.identity))
        XCTAssertEqual(byProcess, .string("deny"))
        let unknown = try await verdict(HeavyRunCheck(vendor: .claude, sessionID: Self.conversation))
        XCTAssertEqual(unknown, .string("allow"))

        _ = try await running.daemon.handle(
            .updateSettings(Settings(sleepMode: .off, monitoringEnabled: false)), context: .inProcess)
        let unwatched = try await verdict(mine)
        XCTAssertEqual(unwatched, .string("allow"))
        await running.runtime.shutdown()
    }

    /// A session that is not the owner's own is not judged: no row, no note.
    func testASessionNotTheOwnersIsLeftAlone() async throws {
        let (fixture, running) = try await start()
        defer { fixture.remove() }
        let box = LeaseNoticeBox(socketURL: try await running.daemon.requireFoundation().paths.socketURL)

        try await cycles(30, fixture, running)

        let desk = try await shownDesk(running)
        XCTAssertEqual(desk.sessionRuns, [])
        XCTAssertNil(box.read(vendor: .codex, sessionID: Self.conversation))
        await running.runtime.shutdown()
    }

    /// The second build in a row (task 338): the client burns next to
    /// nothing, the Gradle daemon left from the first one works for it from
    /// under launchd, its test worker too. Past the queue the run is noticed
    /// with their cores and the session told; a holder's measure has those of
    /// the daemon working for it. What the daemons burned before is nobody's.
    func testABuildInALivingDaemonCountsItsCores() async throws {
        let client = Self.process(pid: 6_002, parent: 6_000, ago: 28, path: Self.javaPath, basename: "java")
        let daemon = Self.process(pid: 7_000, parent: 1, ago: 9_000, path: Self.javaPath, basename: "java")
        let worker = Self.process(pid: 7_001, parent: 7_000, ago: 20, path: Self.javaPath, basename: "java")
        let held = Self.process(pid: 8_000, parent: 1, ago: 9_000, path: Self.javaPath, basename: "java")
        let sockets = FixedConnections([
            6_002: .init(links: [.init(local: 54_135, remote: 53_971)]),
            7_000: .init(listening: [53_971], links: [.init(local: 53_971, remote: 54_135)]),
            5_555: .init(links: [.init(local: 54_200, remote: 53_800)]),
            8_000: .init(listening: [53_800], links: [.init(local: 53_800, remote: 54_200)]),
        ])
        let (fixture, running) = try await start(
            extra: [client, daemon, worker, held], sockets: sockets,
            rates: [6_001: 0.1, 7_000: 1, 7_001: Self.ncpu - 1, 5_353: 1, 5_555: 0, 8_000: 4],
            burned: [7_000: 9_000, 8_000: 9_000],
            lines: [7_000: Self.gradleLine, 8_000: Self.gradleLine])
        defer { fixture.remove() }
        _ = try await Self.makeTheSessionOwn(running.daemon)
        let box = LeaseNoticeBox(socketURL: try await running.daemon.requireFoundation().paths.socketURL)
        try await takePlace(running)

        try await cycles(3, fixture, running)
        let early = try await shownDesk(running)
        XCTAssertLessThanOrEqual(early.holders.first?.cores ?? 99, 5.01, "the daemon's past is in the measure")

        try await cycles(23, fixture, running)
        let desk = try await shownDesk(running)
        let run = try XCTUnwrap(desk.sessionRuns.first, "a build in a living daemon went unnoticed")
        XCTAssertEqual(desk.sessionRuns.count, 1)
        XCTAssertEqual(run.key, "6000-\(Self.shell.identity.startTime)")
        XCTAssertEqual(run.cores, Self.ncpu + 0.1, accuracy: 0.01)
        XCTAssertEqual(desk.holders.first?.cores ?? 0, 5, accuracy: 0.01)
        XCTAssertNotNil(box.read(vendor: .codex, sessionID: Self.conversation))

        // The build ended and the daemon lives on, at work for somebody
        // else: the holder keeps its own tree alone.
        sockets.set(5_555, to: .init())
        sockets.set(8_000, to: .init(listening: [53_800], links: [.init(local: 53_800, remote: 60_000)]))
        try await cycles(8, fixture, running)
        let after = try await shownDesk(running)
        XCTAssertEqual(after.holders.first?.cores ?? 0, 1, accuracy: 0.01)
        await running.runtime.shutdown()
    }

    /// No build daemon on the Mac: no socket is read, and the runs are
    /// measured as they are. An idle daemon: its own sockets alone.
    func testWithoutABusyDaemonNoRunsSocketsAreRead() async throws {
        let sockets = FixedConnections([7_000: .init(listening: [53_971])])
        let idle = Self.process(pid: 7_000, parent: 1, ago: 9_000, path: Self.javaPath, basename: "java")
        for (extra, read) in [([], []), ([idle], [7_000])] as [([ProcessSnapshot], Set<Int32>)] {
            let (fixture, running) = try await start(extra: extra, sockets: sockets, lines: [7_000: Self.gradleLine])
            defer { fixture.remove() }
            _ = try await Self.makeTheSessionOwn(running.daemon)
            try await takePlace(running)
            sockets.forgetAsked()
            try await cycles(26, fixture, running)
            let desk = try await shownDesk(running)
            XCTAssertEqual(desk.sessionRuns.count, 1)
            XCTAssertEqual(desk.sessionRuns.first?.cores ?? 0, Self.ncpu, accuracy: 0.01)
            XCTAssertEqual(desk.holders.first?.cores ?? 0, Self.wrapperTree, accuracy: 0.01)
            XCTAssertEqual(sockets.asked, read)
            await running.runtime.shutdown()
        }
    }

    /// The cycle itself reads which `java` is a build daemon and the list of
    /// processes says it, when Gradle has let its daemon go (task 524): three
    /// cycles, for a list composed anew from the remembered reading too.
    func testTheListOfProcessesNamesADetachedBuildDaemon() async throws {
        func java(_ pid: Int32, parent: Int32) -> ProcessSnapshot {
            Self.process(pid: pid, parent: parent, ago: 10, path: Self.javaPath, basename: "java")
        }
        let fixture = try DaemonFixture(
            clock: FixtureClock(Self.now),
            settings: Settings(sleepMode: .off, monitoringEnabled: true, language: .en),
            processes: [
                [Self.agent, java(7_000, parent: 4_242), java(7_100, parent: 4_242)],
                [Self.agent, java(7_000, parent: 1), java(7_100, parent: 1)],
            ],
            signalsRetireProcesses: false)
        defer { fixture.remove() }
        fixture.commandLines = [7_000: Self.gradleLine, 7_100: [Self.javaPath, "-jar", "tests.jar"]]
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        for _ in 0..<3 {
            fixture.clock.advance(by: 5)
            await running.daemon.runSamplingCycle()
            let snapshot = await running.daemon.shared.snapshot()
            let strays = try XCTUnwrap(snapshot).topConsumers.filter { $0.orphaned == true }
            XCTAssertEqual(strays.map(\.pid), [7_000, 7_100])
            XCTAssertEqual(strays.map(\.buildDaemon), ["gradle", nil])
        }
        await running.runtime.shutdown()
    }

    // MARK: - The machine (task 570)

    private static let qemu = process(
        pid: 5_700, parent: 5_252, ago: 30, path: "/sdk/emulator/qemu/darwin-aarch64/qemu-system-aarch64",
        basename: "qemu-system-aarch64")
    private static let avdLine = ["/sdk/emulator/qemu/darwin-aarch64/qemu-system-aarch64", "-avd", "Pixel_9"]

    /// Every core is busy for over three minutes; what the desk makes of it
    /// says how much of that the runs were counted for.
    private func busyDesk(
        rates: [Int32: Double], extra: [ProcessSnapshot] = [], lines: [Int32: [String]] = [:],
        sockets: FixedConnections? = nil, files: (any LoadPlaceFiles)? = nil, open: (any OpenFileIDReading)? = nil,
        places: [ProcessSnapshot] = [wrapper]
    ) async throws -> (DaemonFixture, RunningDaemon, LoadDesk) {
        var host = FixtureHostConditions()
        host.cpuPercent = MachineCPUShare(percent: 100)
        let (fixture, running) = try await start(
            extra: extra, sockets: sockets, rates: rates, lines: lines, host: host, files: files, open: open)
        _ = try await Self.makeTheSessionOwn(running.daemon)
        for wrapper in places { try await takePlace(running, wrapper) }
        try await cycles(40, fixture, running)
        return (fixture, running, try XCTUnwrap(running.daemon.loadDeskWiring.desk))
    }

    private func answer(_ desk: LoadDesk, _ fixture: DaemonFixture) async -> MachineRoom.Answer {
        await desk.room.answer(at: fixture.clock.now(), usual: LoadShare(cpus: 1, memoryMB: 1))
    }

    func testWhatIsNotTheRunsKeepsTheMachineBusy() async throws {
        let (fixture, running, desk) = try await busyDesk(rates: [5_353: Self.ncpu * 0.4])
        defer { fixture.remove() }
        let busy = await answer(desk, fixture)
        XCTAssertEqual(busy, .busy(.cores(Int((Self.ncpu * 0.6).rounded()))))
        times?.set(5_353, to: Self.ncpu * 0.6)
        try await cycles(40, fixture, running)
        let usual = await answer(desk, fixture)
        XCTAssertEqual(usual, .usual)
        await running.runtime.shutdown()
    }

    /// An emulator or a simulator is nobody's run, though a run started it;
    /// another machine of `qemu` is the run's.
    func testAnEmulatorOfARunIsNotTheRuns() async throws {
        let simulator = Self.process(
            pid: 5_710, parent: 5_252, ago: 30, path: "/Library/Developer/launchd_sim", basename: "launchd_sim")
        let app = Self.process(pid: 5_711, parent: 5_710, ago: 20, path: "/sim/App", basename: "App")
        for (extra, burning, line, isBusy) in [
            ([Self.qemu], 5_700, Self.avdLine, true), ([Self.qemu], 5_700, ["qemu-system-aarch64", "-m", "4096"], false),
            ([simulator, app], 5_711, [], true),
        ] as [([ProcessSnapshot], Int32, [String], Bool)] {
            let (fixture, running, desk) = try await busyDesk(
                rates: [burning: Self.ncpu], extra: extra, lines: [5_700: line])
            defer { fixture.remove() }
            let found = await answer(desk, fixture)
            XCTAssertEqual(found, isBusy ? .busy(.cores(Int(Self.ncpu))) : .usual, "\(extra[0].basename) \(line)")
            await running.runtime.shutdown()
        }
    }

    /// Its time went to the run that started it, all at once.
    func testTheCycleAnEmulatorEndedInIsNotMeasured() async throws {
        let (fixture, running, desk) = try await busyDesk(
            rates: [5_700: 1], extra: [Self.qemu], lines: [5_700: Self.avdLine])
        defer { fixture.remove() }
        let before = await desk.room.measuredTill
        XCTAssertEqual(before, fixture.clock.now())
        fixture.processProvider.list(Self.table)
        try await cycles(1, fixture, running)
        let last = await desk.room.measuredTill
        XCTAssertEqual(last, before)
        try await cycles(1, fixture, running)
        let next = await desk.room.measuredTill
        XCTAssertEqual(next, fixture.clock.now())
        await running.runtime.shutdown()
    }

    /// A Kotlin daemon serves two builds: its cores are taken away once.
    func testADaemonOfTwoRunsIsCountedOnce() async throws {
        let second = Self.process(pid: 5_800, parent: 4_242, ago: 60, path: Self.wrapperPath, basename: "saqlume-run")
        let step = Self.process(pid: 5_801, parent: 5_800, ago: 40, path: Self.javaPath, basename: "java")
        let daemon = Self.process(pid: 8_000, parent: 1, ago: 9_000, path: Self.javaPath, basename: "java")
        let sockets = FixedConnections([
            5_555: .init(links: [.init(local: 54_200, remote: 53_800)]),
            5_801: .init(links: [.init(local: 54_201, remote: 53_800)]),
            8_000: .init(
                listening: [53_800], links: [.init(local: 53_800, remote: 54_200), .init(local: 53_800, remote: 54_201)]),
        ])
        let (fixture, running, desk) = try await busyDesk(
            rates: [8_000: Self.ncpu * 0.3], extra: [second, step, daemon], lines: [8_000: Self.gradleLine],
            sockets: sockets, places: [Self.wrapper, second])
        defer { fixture.remove() }
        let holders = await desk.state().holders.count
        XCTAssertEqual(holders, 2)
        let found = await answer(desk, fixture)
        XCTAssertEqual(found, .busy(.cores(Int((Self.ncpu * 0.7).rounded()))))
        await running.runtime.shutdown()
    }

    /// The run of a place of the file queue is the parent of the `perl` that
    /// holds it. While nobody is found to hold it the cycle is not measured,
    /// and a `perl` that waited is found once it has the place.
    func testARunOfTheFileQueueIsTheRuns() async throws {
        let script = Self.process(pid: 9_000, parent: 1, ago: 500, path: "/bin/bash", basename: "bash")
        let perl = Self.process(pid: 9_001, parent: 9_000, ago: 400, path: "/usr/bin/perl", basename: "perl")
        let work = Self.process(pid: 9_002, parent: 9_000, ago: 300, path: "/usr/bin/swift", basename: "swift")
        let files = OnePlaceTaken(place: 2)
        let open = HandOpenFiles()
        let (fixture, running, desk) = try await busyDesk(
            rates: [9_002: Self.ncpu * 0.9], extra: [script, perl, work], files: files, open: open, places: [])
        defer { fixture.remove() }
        let unknown = await desk.room.looks
        XCTAssertEqual(unknown, 0)
        open.set(perl.identity, [OnePlaceTaken.file])
        try await cycles(40, fixture, running)
        var found = await answer(desk, fixture)
        XCTAssertEqual(found, .usual)
        times?.set(9_002, to: Self.ncpu * 0.1)
        try await cycles(40, fixture, running)
        found = await answer(desk, fixture)
        XCTAssertEqual(found, .busy(.cores(Int((Self.ncpu * 0.9).rounded()))))
        await running.runtime.shutdown()
    }

    /// A run that asks for nothing for ten minutes does no work, in the desk
    /// or past it.
    func testRunsThatDoNoWorkAreKnown() async throws {
        let script = Self.process(pid: 9_000, parent: 1, ago: 500, path: "/bin/bash", basename: "bash")
        let perl = Self.process(pid: 9_001, parent: 9_000, ago: 400, path: "/usr/bin/perl", basename: "perl")
        let open = HandOpenFiles()
        open.set(perl.identity, [OnePlaceTaken.file])
        let (fixture, running, desk) = try await busyDesk(
            rates: [:], extra: [script, perl], files: OnePlaceTaken(place: 2), open: open)
        defer { fixture.remove() }
        var quiet = await (desk.book.quiet.count, desk.book.quietPlaces)
        XCTAssertEqual(quiet.0, 0)
        XCTAssertEqual(quiet.1, [])
        try await cycles(90, fixture, running)
        quiet = await (desk.book.quiet.count, desk.book.quietPlaces)
        XCTAssertEqual(quiet.0, 1)
        XCTAssertEqual(quiet.1, [2])
        await running.runtime.shutdown()
    }

    /// The machine cannot list its processes: the desk hears how memory is.
    func testMemoryIsHeardWithNoListOfProcesses() async throws {
        var host = FixtureHostConditions()
        host.memoryPressure = .critical
        let (fixture, running) = try await start(host: host)
        defer { fixture.remove() }
        let desk = try XCTUnwrap(running.daemon.loadDeskWiring.desk)
        fixture.clock.advance(by: 300)
        let stale = await answer(desk, fixture)
        XCTAssertEqual(stale, .usual)
        fixture.processProvider.fail(with: SystemProcessError.couldNotRun)
        try await cycles(1, fixture, running)
        let heard = await answer(desk, fixture)
        XCTAssertEqual(heard, .busy(.memory))
        await running.runtime.shutdown()
    }

    // MARK: - Helpers

    private static let javaPath = "/opt/homebrew/opt/openjdk/bin/java"
    private static let gradleLine = [javaPath, "-Xmx8g", "-cp", "/Users/me/.gradle/gradle.jar",
                                     "org.gradle.launcher.daemon.bootstrap.GradleDaemon", "9.5.0"]

    private func start(
        language: AppLanguage = .en, extra: [ProcessSnapshot] = [], sockets: FixedConnections? = nil,
        rates: [Int32: Double]? = nil, burned: [Int32: Double] = [:], lines: [Int32: [String]] = [:],
        host: FixtureHostConditions = FixtureHostConditions(), files: (any LoadPlaceFiles)? = nil,
        open: (any OpenFileIDReading)? = nil
    ) async throws -> (DaemonFixture, RunningDaemon) {
        let fixture = try DaemonFixture(
            clock: FixtureClock(Self.now),
            settings: Settings(sleepMode: .off, monitoringEnabled: true, language: language),
            host: host,
            processes: [Self.table + extra],
            signalsRetireProcesses: false)
        fixture.loadPlaceFiles = files
        fixture.openFileIDs = open
        let times = BurningTimes(clock: fixture.clock, since: Self.now, rates: rates ?? [
            6_001: Self.ncpu, 5_353: Self.wrapperTree / 3, 5_555: Self.wrapperTree * 2 / 3,
        ], burned: burned)
        self.times = times
        fixture.runTimes = times
        fixture.localConnections = sockets
        fixture.commandLines = [6_000: ["/bin/zsh", "-lc", "java -jar big.jar"]].merging(lines) { $1 }
        // The conversation the session's hook names: where its notes go.
        fixture.sessionMetadataByPID[Self.agent.identity.pid] = AgentSessionMetadata(
            name: "load-150", reportedState: nil, sessionID: Self.conversation)
        let running = try await fixture.start()
        await running.daemon.runSamplingCycle()
        fixture.clock.advance(by: LoadBook.grace + 1)
        return (fixture, running)
    }

    /// The wrapper takes a place and locks it: a holder whose root is it.
    private func takePlace(_ running: RunningDaemon, _ wrapper: ProcessSnapshot = wrapper) async throws {
        nextConnection += 1
        running.daemon.connectionOpened(nextConnection)
        let context = RequestContext(callerIdentity: wrapper.identity, connection: nextConnection)
        let granted = try await running.daemon.handle(.takeLoadPlace(LoadPlaceRequest(
            label: "check", command: ["scripts/check.sh"], cwd: "/private/project")), context: context)
        guard case let .string(token)? = granted.payload["token"] else { return XCTFail("\(granted.payload)") }
        _ = try await running.daemon.handle(.loadPlaceLocked(token: token), context: context)
    }

    private func cycles(_ count: Int, _ fixture: DaemonFixture, _ running: RunningDaemon) async throws {
        for _ in 0..<count {
            fixture.clock.advance(by: 5)
            await running.daemon.runSamplingCycle()
        }
    }

    private func shownDesk(_ running: RunningDaemon) async throws -> LoadDeskState {
        let snapshot = await running.daemon.shared.snapshot()
        return try XCTUnwrap(snapshot?.loadDesk)
    }

    @discardableResult
    private static func makeTheSessionOwn(_ daemon: LiveHelperDaemon) async throws -> AgentSession {
        let drawn = await daemon.shared.snapshot()?.agents.first
        let row = try XCTUnwrap(drawn)
        _ = try await daemon.handle(.setSessionOwn(.session(row.id), own: true), context: .inProcess)
        return row
    }

    private static func process(
        pid: Int32, parent: Int32, ago: TimeInterval, path: String, basename: String
    ) -> ProcessSnapshot {
        ProcessSnapshot(
            identity: ProcessIdentity(
                pid: pid, startTime: UInt64(now.addingTimeInterval(-ago).timeIntervalSince1970 * 1_000_000),
                uid: getuid()),
            parentPID: parent, resolvedExecutablePath: path, cwd: "/private/project",
            cpuPercent: MachineCPUShare(percent: 0), residentBytes: 1_024, basename: basename)
    }
}

/// Processes that burn their rate of cores by the fixture's clock, a rate a
/// case may change between cycles; the rest burn nothing.
private final class BurningTimes: RunTimeReading, @unchecked Sendable {
    private let lock = NSLock()
    private let clock: FixtureClock
    private var rates: [Int32: Double]
    private var burned: [Int32: Double]
    private var starving: [Int32: Double] = [:]
    private var waited: [Int32: Double] = [:]
    private var last: Date

    init(clock: FixtureClock, since: Date, rates: [Int32: Double], burned: [Int32: Double] = [:]) {
        self.burned = burned
        self.clock = clock
        self.last = since
        self.rates = rates
    }

    func set(_ pid: Int32, to rate: Double) {
        lock.withLock {
            burnSoFar()
            rates[pid] = rate
        }
    }

    /// The cores it is ready for from now on and does not get.
    func starve(_ pid: Int32, of cores: Double) {
        lock.withLock {
            burnSoFar()
            starving[pid] = cores
        }
    }

    func times(of identity: ProcessIdentity) -> RunTimes? {
        lock.withLock {
            burnSoFar()
            return RunTimes(
                own: burned[identity.pid] ?? 0, reaped: 0, waiting: waited[identity.pid] ?? 0)
        }
    }

    private func burnSoFar() {
        let now = clock.now()
        let elapsed = now.timeIntervalSince(last)
        for (pid, rate) in rates { burned[pid, default: 0] += rate * elapsed }
        for (pid, rate) in starving { waited[pid, default: 0] += rate * elapsed }
        last = now
    }
}

/// Two places, one of them held by somebody past the desk.
struct OnePlaceTaken: LoadPlaceFiles {
    static let file = LoadFileID(device: 1, inode: 570)

    let place: Int

    func probe(_ places: [Int]) -> LoadPlaceProbe {
        LoadPlaceProbe(
            available: true, free: places.filter { $0 != place },
            taken: places.contains(place) ? [LoadTakenPlace(place: place, label: "check")] : [])
    }

    func fileIDs(_ places: [Int]) -> Set<LoadFileID> { places.contains(place) ? [Self.file] : [] }

    func beyond(_ places: Int) -> [Int] { [] }
}

final class HandOpenFiles: OpenFileIDReading, @unchecked Sendable {
    private let lock = NSLock()
    private var open: [ProcessIdentity: Set<LoadFileID>] = [:]

    func set(_ process: ProcessIdentity, _ files: Set<LoadFileID>) { lock.withLock { open[process] = files } }

    func fileIDs(of identity: ProcessIdentity) -> Set<LoadFileID> { lock.withLock { open[identity] ?? [] } }
}

/// Sockets a case made up, which it may change between cycles, and whose
/// were asked for.
private final class FixedConnections: LocalConnectionReading, @unchecked Sendable {
    private let lock = NSLock()
    private var sockets: [Int32: LocalConnections]
    private var askedPIDs: Set<Int32> = []

    init(_ sockets: [Int32: LocalConnections]) { self.sockets = sockets }

    var asked: Set<Int32> { lock.withLock { askedPIDs } }

    func forgetAsked() { lock.withLock { askedPIDs = [] } }

    func set(_ pid: Int32, to connections: LocalConnections) { lock.withLock { sockets[pid] = connections } }

    func connections(of identity: ProcessIdentity) -> LocalConnections {
        lock.withLock {
            askedPIDs.insert(identity.pid)
            return sockets[identity.pid] ?? LocalConnections()
        }
    }
}
